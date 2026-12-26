import Foundation
import OSLog
import QuartzCore
import SwiftUI

enum VideoDetailPlayURLLoadMode {
    case normal, playbackRecovery
    var startMessage: String { self == .normal ? "start" : "start recovery" }
    var allowsStartupCache: Bool { self == .normal }
    var allowsNetworkFailureCacheFallback: Bool { self == .normal }
}

private typealias VideoDetailPlayURLFallback = (data: PlayURLData, source: String)

struct VideoDetailPlayURLNotice: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @ObservedObject var placeholderStore: VideoDetailPlayerPlaceholderRenderStore
    var topSpacing: CGFloat = VideoDetailSummarySpacingPolicy.noticeTopSpacing
    let retry: () -> Void
    var body: some View {
        if placeholderStore.selectedPlayVariant == nil {
            switch placeholderStore.playURLState {
            case .failed(let message):
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                        Text("视频加载失败")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                    retryButton(title: "重新加载视频", systemImage: "arrow.clockwise")
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    VideoDetailTheme.secondarySurface,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.top, topSpacing)
            case .idle where placeholderStore.isDetailLoaded:
                retryButton(title: "加载视频", systemImage: "play.rectangle")
                    .padding(.top, topSpacing)
            default: EmptyView()
            }
        } else if placeholderStore.selectedPlayVariant?.isPlayable == false {
            Label("当前清晰度档位暂不可播放", systemImage: "lock.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    VideoDetailTheme.secondarySurface,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.top, topSpacing)
        }
    }
    private func retryButton(title: String, systemImage: String) -> some View {
        Button(action: retry) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(appTintColor)
        .frame(minHeight: 44)
    }
}

extension VideoDetailViewModel {
    private static var coldStartPackageWarmupPlayerCreationWait: TimeInterval { 0.08 }
    private static var cachedPlayURLStartupPackageWarmupPlayerCreationWait: TimeInterval { 0.16 }
    private static var historyResumeWarmupPlayerCreationWait: TimeInterval {
        ResourceLoadingExperiment.resumeWarmupWait(
            normalBudget: PlaybackEnvironment.current.shouldPreferConservativePlayback ? 0.18 : 0.12)
    }
    var playURLRecoveryTimeoutNanoseconds: UInt64 {
        PlaybackEnvironment.current.shouldPreferConservativePlayback ? 9_000_000_000 : 7_500_000_000
    }
    var playURLFullRecoveryTimeoutNanoseconds: UInt64 {
        PlaybackEnvironment.current.shouldPreferConservativePlayback ? 12_000_000_000 : 10_000_000_000
    }
    func retryPlayURL() async {
        guard !isPlaybackTerminatedForNavigation else { return }
        isPlaybackInvalidatedForNavigation = false
        await loadPlayURL()
    }
    func loadPlayURLIfNeeded() async {
        guard !isPlaybackTerminatedForNavigation, !isPlaybackInvalidatedForNavigation, selectedPlayVariant == nil,
            !playURLState.isLoading
        else { return }
        await loadPlayURL()
    }
    func schedulePlayURLLoadIfNeeded() {
        guard !isPlaybackInvalidatedForNavigation, selectedPlayVariant == nil, !playURLState.isLoading else { return }
        trackBackgroundTask(Task(priority: .userInitiated) { [weak self] in await self?.loadPlayURLIfNeeded() })
    }
    func applyWebPageFastStartPlayURLData(_ data: PlayURLData, cid: Int) async {
        guard !isPlaybackTerminatedForNavigation, !isPlaybackInvalidatedForNavigation,
            selectedPlayVariant == nil, !playURLState.isLoading,
            isCurrentPlaybackContext(bvid: detail.bvid, cid: cid, page: nil)
        else { return }
        let signpostState = PlayerMetricsLog.beginSignpostedInterval(
            "VideoDetailPlayURL", message: "bvid=\(detail.bvid) cid=\(cid) mode=webpageFastStart")
        var signpostMessage = "bvid=\(detail.bvid) webpageFastStart"
        defer { PlayerMetricsLog.endSignpostedInterval("VideoDetailPlayURL", signpostState, message: signpostMessage) }
        beginPlaybackLoad()
        playURLState = .loading
        playURLLoadStartTime = CACurrentMediaTime()
        playURLElapsedMilliseconds = nil
        lastPlayURLSource = nil
        PlayerMetricsLog.record(
            .playURLStart, metricsID: detail.bvid, title: detail.title, message: "start webpageFastStart")
        PlayerMetricsLog.record(
            .playURLLoaded, metricsID: detail.bvid, title: detail.title,
            message: playURLLoadedMessage(source: "webpageFastStart", data: data))
        await applyPlayURLData(data, cid: cid, page: nil, source: "webpageFastStart")
        signpostMessage = "bvid=\(detail.bvid) webpageFastStart applied"
    }
    func isPlayablePlayURLData(_ data: PlayURLData) -> Bool { playVariants(from: data).contains(where: \.isPlayable) }
    func diagnosticToken(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "-" : String(trimmed.map { $0.isWhitespace || $0 == "|" ? "_" : $0 })
    }
    func loadPlayURL(mode: VideoDetailPlayURLLoadMode = .normal) async {
        #if DEBUG
            let relatedClickContext = PlayerMetricsLog.takeRelatedCandidateClickContext(
                bvid: detail.bvid, cid: selectedCID)
            let startupTraceID = relatedClickContext?.traceID ?? String(UUID().uuidString.prefix(8)).lowercased()
        #else
            let startupTraceID = ""
            let relatedClickContext: PlayerMetricsLog.RelatedCandidateClickContext? = nil
        #endif
        await loadPlayURL(mode: mode, startupTraceID: startupTraceID, relatedClickContext: relatedClickContext)
    }
    func beginFastStartPlayURLOffMainActorIfEligible() -> Bool {
        guard !isPlaybackTerminatedForNavigation, isCurrentVideoContext(),
            selectedPlayVariant == nil, !playURLState.isLoading,
            playbackOptions.usesStartupCaches, let cid = selectedCID
        else { return false }
        let load = beginPlaybackLoad()
        let bvid = detail.bvid
        let pageNumber = selectedPageNumber
        let seedDetail = detail
        let preferredQuality = adaptiveStartupPreferredQuality
        let targetPreferredQuality = targetPlaybackPreferredQuality
        let cdnPreference = libraryStore.effectivePlaybackCDNPreference
        let codecPreference = libraryStore.videoCodecPreference
        let requiresHardwareDecode = libraryStore.forceHardwareDecodeEnabled
        let prefersBackupAudioURL = libraryStore.prefersBackupAudioURL
        let cookieHeader = sessionStore.cookieHeader()
        let durationHint = detail.duration.map(TimeInterval.init)
        let hasReusableStandby = VideoPlaybackStandbyPool.shared.hasReusableEntry(bvid: bvid, cid: cid)
        let api = self.api
        let joinGrace = PlaybackEnvironment.current.preferredPendingPlayURLJoinGrace
        let mode: VideoDetailPlayURLLoadMode = .normal
        if let syncHit = VideoPreloadCenter.shared.peekStartupPlayURL(
            for: bvid, cid: cid, page: pageNumber, preferredQuality: preferredQuality)
        {
            let cachedVariants = playVariants(from: syncHit.data)
            let needsRefetch = shouldRefetchForStartupQuality(syncHit.data)
            let acceptsQuality = Self.canAcceptCachedPlayURLForStartup(
                data: syncHit.data, variants: cachedVariants, requestedQuality: requestedPlaybackQuality,
                requiresExactRequestedQuality: didSelectPlayVariantManually)
            if !needsRefetch, acceptsQuality,
                prepareHistoryResumeSynchronouslyIfPossible(syncHit.data, cid: cid) == false
            {
                let loadedSource = syncHit.kind == .cache ? "cache" : "playableCache"
                let startAt = CACurrentMediaTime()
                playURLState = .loading
                playURLLoadStartTime = startAt
                playURLElapsedMilliseconds = nil
                lastPlayURLSource = nil
                PlayerMetricsLog.record(.playURLStart, metricsID: bvid, title: detail.title, message: mode.startMessage)
                PlayerMetricsLog.record(
                    .playURLLoaded, metricsID: bvid, title: detail.title,
                    message: playURLLoadedMessage(source: loadedSource, data: syncHit.data))
                let afterHistoryGate = CACurrentMediaTime()
                finishApplyingPlayURLDataSynchronously(
                    syncHit.data, cid: cid, page: pageNumber, source: loadedSource,
                    applyStageStart: startAt, afterHistoryGate: afterHistoryGate)
                trackBackgroundTask(
                    Task(priority: .userInitiated) {
                        await VideoPreloadCenter.shared.updatePlaybackPreferences(
                            preferredQuality: preferredQuality, targetPreferredQuality: targetPreferredQuality,
                            cdnPreference: cdnPreference)
                        await VideoPreloadCenter.shared.prioritizePlayback(for: seedDetail)
                    })
                return true
            }
        }
        playURLState = .loading
        playURLLoadStartTime = CACurrentMediaTime()
        playURLElapsedMilliseconds = nil
        lastPlayURLSource = nil
        PlayerMetricsLog.record(.playURLStart, metricsID: bvid, title: detail.title, message: mode.startMessage)
        isInitialLoadInFlight = true
        let detachedTask = Task.detached(priority: .userInitiated) { [weak self] in
            let lookup = await VideoPreloadCenter.shared.resolveStartupPlayURL(
                for: seedDetail, cid: cid, page: pageNumber, preferredQuality: preferredQuality,
                targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference,
                waitsForPending: true, maximumPendingWait: joinGrace)
            let candidateForPrebuild = lookup.primary?.data ?? lookup.playableFallback
            if !hasReusableStandby, let data = candidateForPrebuild,
                let variant = VideoPlaybackStandbyPool.selectDefaultVariant(
                    from: data, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
                    codecPreference: codecPreference, requiresHardwareDecode: requiresHardwareDecode,
                    prefersBackupAudioURL: prefersBackupAudioURL),
                !variant.isProgressiveFastStart,
                let videoURL = variant.videoURL, let audioURL = variant.audioURL,
                let videoStream = variant.videoStream, let audioStream = variant.audioStream,
                videoStream.segmentBase?.indexByteRange != nil,
                audioStream.segmentBase?.indexByteRange != nil
            {
                let videoTrack = HLSBridgeTrack(
                    url: videoURL, fallbackURLs: videoStream.backupPlayURLs(cdnPreference: cdnPreference),
                    stream: videoStream, mediaType: .video, dynamicRange: variant.dynamicRange)
                let audioTrack = HLSBridgeTrack(
                    url: audioURL,
                    fallbackURLs: audioStream.fallbackPlayURLs(cdnPreference: cdnPreference, selectedURL: audioURL),
                    stream: audioStream, mediaType: .audio)
                let headers = BiliHLSManifestBuilder.httpHeaders(
                    referer: "https://www.bilibili.com/video/\(bvid)", cookieHeader: cookieHeader)
                Task.detached(priority: .userInitiated) {
                    _ = await LocalHLSBridge.prebuildRoutePlan(
                        videoTrack: videoTrack, audioTrack: audioTrack, durationHint: durationHint,
                        headers: headers, metricsID: bvid, priority: .userInitiated)
                }
            }
            var prefetchedNetworkData: PlayURLData?
            if lookup.primary == nil && lookup.playableFallback == nil {
                prefetchedNetworkData = try? await api.fetchStartupPlayURL(
                    bvid: bvid, cid: cid, page: pageNumber, preferredQuality: preferredQuality,
                    requestSource: .foreground)
            }
            await self?.finishPreheatedFastStartPlayURL(
                lookup: lookup, prefetchedNetworkData: prefetchedNetworkData, cid: cid, page: pageNumber,
                load: load)
        }
        trackBackgroundTask(detachedTask)
        return true
    }
    private func finishPreheatedFastStartPlayURL(
        lookup: VideoStartupPlayURLCacheLookup, prefetchedNetworkData: PlayURLData?, cid: Int, page: Int?, load: PlaybackLoad
    ) async {
        defer { isInitialLoadInFlight = false }
        guard isCurrentPlaybackLoad(load, cid: cid, page: page)
        else { return }
        var deferredPlayableFallback: VideoDetailPlayURLFallback?
        do {
            if let cachedMessage = await consumeStartupPlayURLCacheLookup(
                lookup, cid: cid, page: page, mode: .normal, deferredFallback: &deferredPlayableFallback)
            {
                _ = cachedMessage
                return
            }
            let data: PlayURLData
            if let prefetchedNetworkData, isPlayablePlayURLData(prefetchedNetworkData) {
                data = prefetchedNetworkData
            } else {
                data = try await startupPlayURLForDefaultQuality(bvid: detail.bvid, cid: cid, page: page)
            }
            guard isCurrentPlaybackLoad(load, cid: cid, page: page) else { return }
            guard isPlayablePlayURLData(data) else { throw BiliAPIError.emptyPlayURL }
            let redirected = await prepareHistoryResumeBeforeApplyingPlayURL(data, cid: cid)
            guard isCurrentPlaybackLoad(load) else { return }
            if redirected {
                await loadPlayURL(mode: .normal)
                return
            }
            _ = await applyNetworkPlayURLData(data, cid: cid, page: page)
        } catch {
            guard isCurrentPlaybackLoad(load) else { return }
            _ = await handlePlayURLLoadingError(
                error, cid: cid, page: page, mode: .normal, deferredPlayableFallback: deferredPlayableFallback)
        }
    }
    private func loadPlayURL(
        mode: VideoDetailPlayURLLoadMode, startupTraceID: String,
        relatedClickContext: PlayerMetricsLog.RelatedCandidateClickContext? = nil
    ) async {
        guard isCurrentVideoContext() else { return }
        let load = beginPlaybackLoad()
        let traceSuffix = startupTraceID.isEmpty ? "" : " traceID=\(startupTraceID)"
        let signpostState = PlayerMetricsLog.beginSignpostedInterval(
            "VideoDetailPlayURL", message: "bvid=\(detail.bvid) cid=\(selectedCID ?? 0) mode=\(mode)\(traceSuffix)")
        var signpostMessage = "bvid=\(detail.bvid) loading\(traceSuffix)"
        defer { PlayerMetricsLog.endSignpostedInterval("VideoDetailPlayURL", signpostState, message: signpostMessage) }
        playURLState = .loading
        playURLLoadStartTime = CACurrentMediaTime()
        playURLElapsedMilliseconds = nil
        lastPlayURLSource = nil
        #if DEBUG
            PlayerMetricsLog.beginStartupTrace(metricsID: detail.bvid, traceID: startupTraceID)
            PlayerMetricsLog.recordStartupTraceEvent(
                metricsID: detail.bvid, event: "playURLStart",
                fields: ["cid": String(selectedCID ?? 0), "mode": mode.startMessage])
            let startMessage = "\(mode.startMessage) traceID=\(startupTraceID)"
        #else
            let startMessage = mode.startMessage
        #endif
        if mode == .playbackRecovery { cancelStartupPlayURLTask() }
        PlayerMetricsLog.record(.playURLStart, metricsID: detail.bvid, title: detail.title, message: startMessage)
        guard let cid = selectedCID else {
            resetPlayURLStateForFailure("没有找到视频 CID，无法请求播放地址")
            signpostMessage = "bvid=\(detail.bvid) missing cid"
            return
        }
        let pageNumber = selectedPageNumber
        #if DEBUG
            var relatedPrefetchState: String?
            if let relatedClickContext {
                relatedPrefetchState = await VideoPreloadCenter.shared.relatedRowPlayURLPrefetchStateAtClick(
                    bvid: detail.bvid, cid: cid, page: pageNumber, preferredQuality: adaptiveStartupPreferredQuality,
                    relatedTraceID: relatedClickContext.traceID, clickAt: relatedClickContext.clickedAt,
                    stateBeforePreload: relatedClickContext.state, relatedPreloadSource: relatedClickContext.source)
                PlayerMetricsLog.record(
                    .startupScheduler, metricsID: detail.bvid, title: detail.title,
                    message:
                        "relatedPrefetchAtClick \(relatedPrefetchState ?? "unknown") funnel=\(PlayerMetricsLog.relatedPrefetchFunnelSummary())"
                )
            }
            PlayerMetricsLog.recordStartupTraceEvent(
                metricsID: detail.bvid, event: "foregroundLookup",
                fields: [
                    "candidate": "\(detail.bvid):\(cid)",
                    "candidateTraceSource": relatedClickContext?.source ?? "other",
                    "candidateRequestedQuality": String(relatedClickContext?.requestedQuality ?? 0),
                    "candidateRequestedCodecPolicy": relatedClickContext?.requestedCodec ?? "unknown",
                    "prefetchStateAtClick": relatedPrefetchState.flatMap { Self.traceField("stateAtClick", in: $0) }
                        ?? "unknown",
                ])
        #endif
        guard isCurrentPlaybackLoad(load, cid: cid, page: pageNumber) else { return }
        var deferredPlayableFallback: VideoDetailPlayURLFallback?
        do {
            if !(playbackOptions.usesStartupCaches && mode.allowsStartupCache) {
                let preferredQuality = adaptiveStartupPreferredQuality
                let targetPreferredQuality = targetPlaybackPreferredQuality
                let cdnPreference = libraryStore.effectivePlaybackCDNPreference
                trackBackgroundTask(
                    Task(priority: .utility) {
                        await VideoPreloadCenter.shared.updatePlaybackPreferences(
                            preferredQuality: preferredQuality, targetPreferredQuality: targetPreferredQuality,
                            cdnPreference: cdnPreference)
                    })
            }
            if let cachedMessage = await resolveCachedPlayURLForStartup(
                cid: cid, page: pageNumber, mode: mode, deferredFallback: &deferredPlayableFallback)
            {
                signpostMessage = cachedMessage
                return
            }
            #if DEBUG
                let state =
                    relatedPrefetchState.flatMap {
                        RelatedPrefetchClickState(rawValue: Self.traceField("stateAtClick", in: $0) ?? "")
                    } ?? .unknown
                let reason = relatedPrefetchState.flatMap { Self.traceField("missReason", in: $0) }
                PlayerMetricsLog.recordStartupTraceEvent(
                    metricsID: detail.bvid, event: "foregroundMiss",
                    fields: [
                        "consumeResult": RelatedPrefetchDiagnostics.consumeResult(
                            cacheSource: nil, stateAtClick: state, missReason: reason
                        ).rawValue, "missReason": reason ?? "unknown",
                        "candidateTraceSource": relatedClickContext?.source ?? "other",
                    ])
            #endif
            guard isCurrentPlaybackLoad(load, cid: cid, page: pageNumber) else { return }
            let data = try await startupPlayURLForDefaultQuality(bvid: detail.bvid, cid: cid, page: pageNumber)
            guard isCurrentPlaybackLoad(load, cid: cid, page: pageNumber) else { return }
            guard isPlayablePlayURLData(data) else { throw BiliAPIError.emptyPlayURL }
            let redirected = await prepareHistoryResumeBeforeApplyingPlayURL(data, cid: cid)
            guard isCurrentPlaybackLoad(load) else { return }
            if redirected {
                signpostMessage = "bvid=\(detail.bvid) history cid"
                await loadPlayURL(mode: mode, startupTraceID: startupTraceID, relatedClickContext: relatedClickContext)
                return
            }
            signpostMessage = await applyNetworkPlayURLData(data, cid: cid, page: pageNumber)
        } catch {
            guard isCurrentPlaybackLoad(load) else { return }
            signpostMessage = await handlePlayURLLoadingError(
                error, cid: cid, page: pageNumber, mode: mode, deferredPlayableFallback: deferredPlayableFallback)
        }
    }
    #if DEBUG
        private static func traceField(_ key: String, in summary: String) -> String? {
            summary.split(separator: " ").first { $0.hasPrefix("\(key)=") }.map { String($0.dropFirst(key.count + 1)) }
        }
    #endif
    private func resolveCachedPlayURLForStartup(
        cid: Int, page: Int?, mode: VideoDetailPlayURLLoadMode, deferredFallback: inout VideoDetailPlayURLFallback?
    ) async -> String? {
        guard playbackOptions.usesStartupCaches, mode.allowsStartupCache else { return nil }
        let quality = adaptiveStartupPreferredQuality
        let load = currentPlaybackLoad
        let lookup = await VideoPreloadCenter.shared.resolveStartupPlayURL(
            for: detail, cid: cid, page: page, preferredQuality: quality,
            targetPreferredQuality: targetPlaybackPreferredQuality,
            cdnPreference: libraryStore.effectivePlaybackCDNPreference,
            waitsForPending: true,
            maximumPendingWait: PlaybackEnvironment.current.preferredPendingPlayURLJoinGrace)
        guard isCurrentPlaybackLoad(load) else { return "superseded" }
        return await consumeStartupPlayURLCacheLookup(
            lookup, cid: cid, page: page, mode: mode, deferredFallback: &deferredFallback)
    }
    private func consumeStartupPlayURLCacheLookup(
        _ lookup: VideoStartupPlayURLCacheLookup, cid: Int, page: Int?, mode: VideoDetailPlayURLLoadMode,
        deferredFallback: inout VideoDetailPlayURLFallback?
    ) async -> String? {
        let bvid = detail.bvid
        if let primary = lookup.primary {
            let (cacheKind, fallbackSource, loadedSource, loadedSignpost): (String, String, String, String) =
                switch primary.kind {
                case .cache:
                    ("Cache", "cacheFallbackAfterNetworkFailure", "cache", "bvid=\(bvid) cached")
                case .pendingCache:
                    ("PendingCache", "pendingCacheFallbackAfterNetworkFailure", "pendingCache",
                        "bvid=\(bvid) pending cache")
                case .playableCache:
                    ("PlayableCache", "playableCacheFallbackAfterNetworkFailure", "playableCache",
                        "bvid=\(bvid) playable cache")
                }
            if let msg = await resolveStartupCachedPlayURLCandidate(
                primary.data, cid: cid, page: page, mode: mode, cacheKind: cacheKind,
                fallbackSource: fallbackSource, loadedSource: loadedSource,
                loadedSignpost: loadedSignpost, deferredFallback: &deferredFallback)
            {
                return msg
            }
        }
        if let playableData = lookup.playableFallback,
            let msg = await resolveStartupCachedPlayURLCandidate(
                playableData, cid: cid, page: page, mode: mode, cacheKind: "PlayableCache",
                fallbackSource: "playableCacheFallbackAfterNetworkFailure", loadedSource: "playableCache",
                loadedSignpost: "bvid=\(bvid) playable cache", deferredFallback: &deferredFallback)
        {
            return msg
        }
        return nil
    }
    private func resolveStartupCachedPlayURLCandidate(
        _ data: PlayURLData, cid: Int, page: Int?, mode: VideoDetailPlayURLLoadMode, cacheKind: String,
        fallbackSource: String, loadedSource: String, loadedSignpost: String,
        deferredFallback: inout VideoDetailPlayURLFallback?
    ) async -> String? {
        guard !isPlaybackInvalidatedForNavigation else { return "bvid=\(detail.bvid) invalidated" }
        let cachedVariants = playVariants(from: data)
        let needsStartupRefetch = shouldRefetchForStartupQuality(data)
        let acceptsCachedQuality = Self.canAcceptCachedPlayURLForStartup(
            data: data, variants: cachedVariants, requestedQuality: requestedPlaybackQuality,
            requiresExactRequestedQuality: didSelectPlayVariantManually)
        if needsStartupRefetch || !acceptsCachedQuality {
            if mode.allowsNetworkFailureCacheFallback, isPlayablePlayURLData(data),
                (deferredFallback?.data.highestPlayableQuality ?? -1) < data.highestPlayableQuality
            {
                deferredFallback = (data, fallbackSource)
            }
            let bypassKind = needsStartupRefetch ? cacheKind : "\(cacheKind)TargetMiss"
            PlayerMetricsLog.logger.info(
                "playURL\(bypassKind)Bypass bvid=\(self.detail.bvid, privacy: .public) startupPreferred=\(self.adaptiveStartupPreferredQuality ?? 0, privacy: .public) targetPreferred=\(self.targetPlaybackPreferredQuality ?? 0, privacy: .public) cachedQualities=\(Self.qualitySummary(data.playVariants), privacy: .public)"
            )
            return nil
        }
        if isCurrentPlaybackContext(bvid: detail.bvid, cid: cid, page: page) {
            PlayerMetricsLog.record(
                .playURLLoaded, metricsID: detail.bvid, title: detail.title,
                message: playURLLoadedMessage(source: loadedSource, data: data))
            await applyPlayURLData(data, cid: cid, page: page, source: loadedSource)
        }
        #if DEBUG
            let variantCount = String(data.playVariants.filter(\.isPlayable).count)
            let reqQ = String(adaptiveStartupPreferredQuality ?? 0)
            PlayerMetricsLog.recordStartupTraceEvent(
                metricsID: detail.bvid,
                event: loadedSource == "pendingCache" ? "foregroundJoinedPending" : "foregroundCacheHit",
                fields: [
                    "consumeResult": RelatedPrefetchDiagnostics.consumeResult(
                        cacheSource: loadedSource, stateAtClick: .unknown, missReason: nil
                    ).rawValue, "source": loadedSource, "q": reqQ, "variantCount": variantCount,
                ])
            PlayerMetricsLog.recordStartupTraceEvent(
                metricsID: detail.bvid, event: "playURLResolved",
                fields: ["source": loadedSource, "variantCount": variantCount, "requestedQuality": reqQ])
        #endif
        if let trace = await VideoPreloadCenter.shared.takeRelatedEarlyPlayURLPrefetchTrace(for: detail.bvid) {
            PlayerMetricsLog.record(
                .startupScheduler, metricsID: detail.bvid, title: detail.title,
                message: RelatedPlaybackEarlyPlayURLPrefetchPolicy.diagnosticMessage(
                    event: "consumed", targetBVID: detail.bvid, disposition: trace.disposition,
                    leadMilliseconds: trace.leadMilliseconds()))
        }
        return loadedSignpost
    }
    private func applyNetworkPlayURLData(_ data: PlayURLData, cid: Int, page: Int?) async -> String {
        let bvid = detail.bvid
        guard !Task.isCancelled else { return "bvid=\(bvid) cancelled" }
        guard isCurrentPlaybackContext(bvid: bvid, cid: cid, page: page) else { return "bvid=\(bvid) invalidated" }
        let preferredQuality = adaptiveStartupPreferredQuality
        let targetQuality = targetPlaybackPreferredQuality
        let cdnPreference = libraryStore.effectivePlaybackCDNPreference
        trackBackgroundTask(
            Task(priority: .utility) {
                await VideoPreloadCenter.shared.store(
                    data, bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality,
                    targetPreferredQuality: targetQuality, cdnPreference: cdnPreference, warmsMedia: false,
                    mediaWarmupDelay: 0)
            })
        PlayerMetricsLog.record(
            .playURLLoaded, metricsID: bvid, title: detail.title,
            message: playURLLoadedMessage(source: "network", data: data))
        #if DEBUG
            PlayerMetricsLog.recordStartupTraceEvent(
                metricsID: bvid, event: "playURLResolved",
                fields: [
                    "source": "network", "variantCount": String(data.playVariants.filter(\.isPlayable).count),
                    "q": String(adaptiveStartupPreferredQuality ?? 0),
                ])
        #endif
        await applyPlayURLData(data, cid: cid, page: page, source: "network")
        return "bvid=\(bvid) network"
    }
    func applyPlayURLData(_ data: PlayURLData, cid: Int?, page: Int?, source: String = "unknown") async {
        let bvid = detail.bvid
        guard isCurrentPlaybackContext(bvid: bvid, cid: cid, page: page) else { return }
        let load = currentPlaybackLoad
        let applyStageStart = CACurrentMediaTime()
        if let cid, await prepareHistoryResumeBeforeApplyingPlayURL(data, cid: cid) {
            guard isCurrentPlaybackLoad(load) else { return }
            await loadPlayURL()
            return
        }
        guard isCurrentPlaybackLoad(load, cid: cid, page: page) else { return }
        let afterHistoryGate = CACurrentMediaTime()
        if AVPlayerStartupPathOptimizationExperiment.playerCreationWarmupWait(
            normalBudget: Self.cachedPlayURLStartupPackageWarmupPlayerCreationWait) <= 0
        {
            finishApplyingPlayURLDataSynchronously(
                data, cid: cid, page: page, source: source, applyStageStart: applyStageStart,
                afterHistoryGate: afterHistoryGate)
            return
        }
        currentPlayURLData = data
        applyVideoListenAudioVariants(from: data)
        let variants = sortedPlayVariants(playVariants(from: data))
        lastPlayURLSource = source
        playURLElapsedMilliseconds = elapsedMilliseconds(since: playURLLoadStartTime)
        failedPlayVariantIDs.removeAll()
        guard !variants.isEmpty else {
            currentPlayURLData = nil
            clearVideoListenAudioVariants()
            playVariants = []
            selectedPlayVariant = nil
            playURLState = .failed(codecUnavailableMessage())
            return
        }
        let selectedVariant = preferredDefaultVariant(in: variants)
        playVariants = variants
        selectedPlayVariant = selectedVariant
        logSelectedPlayVariant(selectedVariant, availableVariants: variants, source: source)
        #if DEBUG
            PlayerMetricsLog.record(
                .startupScheduler, metricsID: detail.bvid, title: detail.title,
                message: [
                    "qualitySelection", "source=\(source)", "requestedQ=\(adaptiveStartupPreferredQuality ?? 0)",
                    "targetQ=\(targetPlaybackPreferredQuality ?? 0)", "finalQ=\(selectedVariant?.quality ?? 0)",
                    "codec=\(selectedVariant?.codec ?? "-")",
                ].joined(separator: " "))
            PlayerMetricsLog.recordStartupTraceEvent(
                metricsID: detail.bvid, event: "playbackQualitySelected",
                fields: [
                    "requestedQuality": String(adaptiveStartupPreferredQuality ?? 0),
                    "targetQuality": String(targetPlaybackPreferredQuality ?? 0),
                    "playbackFinalQuality": String(selectedVariant?.quality ?? 0),
                    "playbackFinalCodec": selectedVariant?.codec ?? "unknown",
                ])
        #endif
        let afterVariantSelection = CACurrentMediaTime()
        PlayerMetricsLog.record(
            .manifestStage, metricsID: bvid,
            message:
                "urlPlayerApply historyGate=\(Int((afterHistoryGate - applyStageStart) * 1000))ms variants=\(Int((afterVariantSelection - afterHistoryGate) * 1000))ms source=\(source)"
        )
        guard isCurrentPlaybackContext(bvid: bvid, cid: cid, page: page), !isPlaybackInvalidatedForNavigation else {
            return
        }
        let postStageStart = CACurrentMediaTime()
        let resumeTime = consumePendingPlaybackHistoryResumeTime(for: cid)
        let hasReusableStandby = cid.map { VideoPlaybackStandbyPool.shared.hasReusableEntry(bvid: bvid, cid: $0) } ?? false
        if Self.shouldScheduleEarlyPackageWarmupBeforePlayerCreation(
            hasReusableStandby: hasReusableStandby, willAutoplayImmediately: currentPlaybackIntent())
        {
            scheduleSelectedStartupPackageWarmupBeforeFirstFrame(
                selectedVariant, targetVariant: selectedVariant, cid: cid, page: page)
        }
        let afterEarlyWarmup = CACurrentMediaTime()
        scheduleSelectedStartupPackageWarmupAfterFirstFrame(selectedVariant, cid: cid, page: page)
        await waitForStartupPackageWarmupBeforePlayerCreationIfNeeded(
            selectedVariant, targetVariant: selectedVariant, cid: cid, page: page)
        guard isCurrentPlaybackLoad(load, cid: cid, page: page),
            selectedPlayVariant?.id == selectedVariant?.id else { return }
        let afterPrebuildWait = CACurrentMediaTime()
        scheduleHistoryResumeWarmupInBackgroundIfNeeded(selectedVariant, cid: cid, page: page, resumeTime: resumeTime)
        updateStablePlayerViewModelIfNeeded(resumeTimeOverride: resumeTime)
        let afterPlayerCreate = CACurrentMediaTime()
        PlayerMetricsLog.record(
            .manifestStage, metricsID: detail.bvid,
            message:
                "urlPlayerCreate earlyWarm=\(Int((afterEarlyWarmup - postStageStart) * 1000))ms prebuild=\(Int((afterPrebuildWait - afterEarlyWarmup) * 1000))ms create=\(Int((afterPlayerCreate - afterPrebuildWait) * 1000))ms wall=\(Int((afterPlayerCreate - postStageStart) * 1000))ms"
        )
        playURLState = .loaded
        warmSelectedVariantAfterFirstFrameIfNeeded(selectedVariant, cid: cid, page: page)
        scheduleAutomaticCDNRecommendationAfterFirstFrameIfNeeded(variant: selectedVariant, cid: cid, page: page)
        rankPlaybackCDNCandidatesAfterFirstFrameIfNeeded(selectedVariant, cid: cid)
        scheduleHLSRenditionPrebuildAfterFirstFrameIfNeeded(
            startupVariant: selectedVariant, targetVariant: selectedVariant, cid: cid, page: page)
        if let cid { scheduleNextSequencePreloadAfterFirstFrameIfNeeded(cid: cid) }
    }
    private func finishApplyingPlayURLDataSynchronously(
        _ data: PlayURLData, cid: Int?, page: Int?, source: String, applyStageStart: CFTimeInterval,
        afterHistoryGate: CFTimeInterval
    ) {
        let bvid = detail.bvid
        guard isCurrentPlaybackContext(bvid: bvid, cid: cid, page: page) else { return }
        currentPlayURLData = data
        applyVideoListenAudioVariants(from: data)
        let variants = sortedPlayVariants(playVariants(from: data))
        lastPlayURLSource = source
        playURLElapsedMilliseconds = elapsedMilliseconds(since: playURLLoadStartTime)
        failedPlayVariantIDs.removeAll()
        guard !variants.isEmpty else {
            currentPlayURLData = nil
            clearVideoListenAudioVariants()
            playVariants = []
            selectedPlayVariant = nil
            playURLState = .failed(codecUnavailableMessage())
            return
        }
        let selectedVariant = preferredDefaultVariant(in: variants)
        playVariants = variants
        selectedPlayVariant = selectedVariant
        logSelectedPlayVariant(selectedVariant, availableVariants: variants, source: source)
        #if DEBUG
            PlayerMetricsLog.record(
                .startupScheduler, metricsID: detail.bvid, title: detail.title,
                message: [
                    "qualitySelection", "source=\(source)", "requestedQ=\(adaptiveStartupPreferredQuality ?? 0)",
                    "targetQ=\(targetPlaybackPreferredQuality ?? 0)", "finalQ=\(selectedVariant?.quality ?? 0)",
                    "codec=\(selectedVariant?.codec ?? "-")",
                ].joined(separator: " "))
            PlayerMetricsLog.recordStartupTraceEvent(
                metricsID: detail.bvid, event: "playbackQualitySelected",
                fields: [
                    "requestedQuality": String(adaptiveStartupPreferredQuality ?? 0),
                    "targetQuality": String(targetPlaybackPreferredQuality ?? 0),
                    "playbackFinalQuality": String(selectedVariant?.quality ?? 0),
                    "playbackFinalCodec": selectedVariant?.codec ?? "unknown",
                ])
        #endif
        let afterVariantSelection = CACurrentMediaTime()
        PlayerMetricsLog.record(
            .manifestStage, metricsID: bvid,
            message:
                "urlPlayerApply historyGate=\(Int((afterHistoryGate - applyStageStart) * 1000))ms variants=\(Int((afterVariantSelection - afterHistoryGate) * 1000))ms source=\(source)"
        )
        guard isCurrentPlaybackContext(bvid: bvid, cid: cid, page: page), !isPlaybackInvalidatedForNavigation else {
            return
        }
        let postStageStart = CACurrentMediaTime()
        let resumeTime = consumePendingPlaybackHistoryResumeTime(for: cid)
        let hasReusableStandby =
            cid.map { VideoPlaybackStandbyPool.shared.hasReusableEntry(bvid: bvid, cid: $0) } ?? false
        if Self.shouldScheduleEarlyPackageWarmupBeforePlayerCreation(
            hasReusableStandby: hasReusableStandby, willAutoplayImmediately: currentPlaybackIntent())
        {
            scheduleSelectedStartupPackageWarmupBeforeFirstFrame(
                selectedVariant, targetVariant: selectedVariant, cid: cid, page: page)
        }
        let afterEarlyWarmup = CACurrentMediaTime()
        scheduleSelectedStartupPackageWarmupAfterFirstFrame(selectedVariant, cid: cid, page: page)
        scheduleHistoryResumeWarmupInBackgroundIfNeeded(selectedVariant, cid: cid, page: page, resumeTime: resumeTime)
        updateStablePlayerViewModelIfNeeded(resumeTimeOverride: resumeTime)
        let afterPlayerCreate = CACurrentMediaTime()
        PlayerMetricsLog.record(
            .manifestStage, metricsID: detail.bvid,
            message:
                "urlPlayerCreate earlyWarm=\(Int((afterEarlyWarmup - postStageStart) * 1000))ms prebuild=0ms create=\(Int((afterPlayerCreate - afterEarlyWarmup) * 1000))ms wall=\(Int((afterPlayerCreate - postStageStart) * 1000))ms"
        )
        playURLState = .loaded
        warmSelectedVariantAfterFirstFrameIfNeeded(selectedVariant, cid: cid, page: page)
        scheduleAutomaticCDNRecommendationAfterFirstFrameIfNeeded(variant: selectedVariant, cid: cid, page: page)
        rankPlaybackCDNCandidatesAfterFirstFrameIfNeeded(selectedVariant, cid: cid)
        scheduleHLSRenditionPrebuildAfterFirstFrameIfNeeded(
            startupVariant: selectedVariant, targetVariant: selectedVariant, cid: cid, page: page)
        if let cid { scheduleNextSequencePreloadAfterFirstFrameIfNeeded(cid: cid) }
    }
    private func scheduleNextSequencePreloadAfterFirstFrameIfNeeded(cid: Int) {
        guard VideoDetailViewModel.VideoNextPlaybackPreloadPolicy.shouldPreloadAfterFirstFrame(
            isInvalidated: isPlaybackInvalidatedForNavigation, usesStartupCaches: playbackOptions.usesStartupCaches)
        else { return }
        let bvid = detail.bvid
        let preferredQuality = adaptiveStartupPreferredQuality
        let targetQuality = targetPlaybackPreferredQuality
        let cdnPreference = libraryStore.effectivePlaybackCDNPreference
        let api = self.api
        trackBackgroundTask(
            Task(priority: .utility) { [weak self] in
                guard let self, await self.waitForHealthyBufferAfterFirstFrame(),
                    !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation, self.detail.bvid == bvid,
                    self.selectedCID == cid, !PlaybackEnvironment.current.shouldPreferConservativePlayback
                else { return }
                let cachedSeason =
                    (self.detail.isPGCEpisode && self.videoListenPgcSeasonID == self.detail.pgcSeasonID)
                    ? self.videoListenPgcSeasonInfo : nil
                let action = VideoPlaybackCompletionResolver.resolve(
                    order: .listOrder, detail: self.detail, selectedCID: cid, pgcSeasonInfo: cachedSeason,
                    relatedVideos: [])
                let cookieHeader = self.sessionStore.cookieHeader()
                let autoplayEnabled = self.libraryStore.videoDetailAutoplayEnabled
                let codecPreference = self.libraryStore.videoCodecPreference
                let requiresHardwareDecode = self.libraryStore.forceHardwareDecodeEnabled
                let prefersBackupAudioURL = self.libraryStore.prefersBackupAudioURL
                switch action {
                case .selectPage(let nextPage):
                    let pageNumber = (nextPage.page ?? 1) > 1 ? nextPage.page : nil
                    await VideoPreloadCenter.shared.preloadPlayInfo(
                        bvid: bvid, cid: nextPage.cid, page: pageNumber, api: api, preferredQuality: preferredQuality,
                        targetPreferredQuality: targetQuality, cdnPreference: cdnPreference, priority: .utility,
                        preloadSource: "nextPage")
                    guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation, self.detail.bvid == bvid,
                        self.selectedCID == cid, self.playbackContentMode == .video
                    else { return }
                    VideoPlaybackStandbyPool.shared.prewarmOnPress(
                        video: self.detail, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
                        codecPreference: codecPreference, requiresHardwareDecode: requiresHardwareDecode,
                        prefersBackupAudioURL: prefersBackupAudioURL,
                        cookieHeader: cookieHeader, autoplayEnabled: autoplayEnabled,
                        trigger: .postFirstFrameNext, overrideCID: nextPage.cid)
                case .selectUgcSeasonEpisode(let nextVideo):
                    await VideoPreloadCenter.shared.preloadPlayInfo(
                        nextVideo, api: api, preferredQuality: preferredQuality, targetPreferredQuality: targetQuality,
                        cdnPreference: cdnPreference, priority: .utility, warmsMedia: true,
                        mediaWarmupMode: .routePlanOnly, mediaWarmupDelay: 0.1, preloadSource: "nextEpisode")
                    guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation, self.detail.bvid == bvid,
                        self.selectedCID == cid, self.playbackContentMode == .video
                    else { return }
                    VideoPlaybackStandbyPool.shared.prewarmOnPress(
                        video: nextVideo, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
                        codecPreference: codecPreference, requiresHardwareDecode: requiresHardwareDecode,
                        prefersBackupAudioURL: prefersBackupAudioURL,
                        cookieHeader: cookieHeader, autoplayEnabled: autoplayEnabled,
                        trigger: .postFirstFrameNext)
                case .selectPgcEpisode(let nextVideo):
                    await VideoPreloadCenter.shared.preloadPGCEpisode(
                        nextVideo, api: api, preferredQuality: preferredQuality, targetPreferredQuality: targetQuality,
                        cdnPreference: cdnPreference, priority: .utility)
                    guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation, self.detail.bvid == bvid,
                        self.selectedCID == cid, self.playbackContentMode == .video
                    else { return }
                    VideoPlaybackStandbyPool.shared.prewarmOnPress(
                        video: nextVideo, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
                        codecPreference: codecPreference, requiresHardwareDecode: requiresHardwareDecode,
                        prefersBackupAudioURL: prefersBackupAudioURL,
                        cookieHeader: cookieHeader, autoplayEnabled: autoplayEnabled,
                        trigger: .postFirstFrameNext)
                case .pause, .replayCurrent, .selectRelatedVideo:
                    break
                }
            })
    }
    nonisolated static func shouldScheduleEarlyPackageWarmupBeforePlayerCreation(
        hasReusableStandby: Bool, willAutoplayImmediately: Bool
    ) -> Bool {
        !hasReusableStandby && !willAutoplayImmediately
    }
    private func scheduleSelectedStartupPackageWarmupBeforeFirstFrame(
        _ variant: PlayVariant?, targetVariant: PlayVariant?, cid: Int?, page: Int?
    ) {
        guard !isPlaybackInvalidatedForNavigation, let cid, let variant, variant.isPlayable,
            !variant.isProgressiveFastStart
        else { return }
        let bvid = detail.bvid
        let variantID = variant.id
        let durationHint = detail.duration.map(TimeInterval.init)
        let cdnPreference = libraryStore.effectivePlaybackCDNPreference
        let title = detail.title
        trackBackgroundTask(
            Task(priority: .userInitiated) { [weak self, variant, targetVariant] in
                let result = await VideoPreloadCenter.shared.prebuildStartupPackageAndWait(
                    variant: variant, targetVariant: targetVariant, bvid: bvid, cid: cid, page: page,
                    durationHint: durationHint, cdnPreference: cdnPreference, timeout: 0)
                if let trace = await VideoPreloadCenter.shared.takeRelatedStartupPackageWarmupTrace(for: bvid) {
                    PlayerMetricsLog.record(
                        .manifestStage, metricsID: bvid, title: title,
                        message: RelatedPlaybackStartupPackageWarmupPolicy.diagnosticMessage(
                            event: "consumed", targetBVID: bvid, result: trace.disposition.rawValue,
                            packageState: result.rawValue, leadMilliseconds: trace.leadMilliseconds()))
                }
                guard let self, !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation, self.detail.bvid == bvid,
                    self.selectedCID == cid, self.selectedPlayVariant?.id == variantID
                else { return }
                PlayerMetricsLog.record(
                    .manifestStage, metricsID: bvid, title: title,
                    message: "startupWarmEarly=\(result.rawValue) q\(variant.quality)")
            })
    }
    private func scheduleSelectedStartupPackageWarmupAfterFirstFrame(_ variant: PlayVariant?, cid: Int?, page: Int?) {
        guard !isPlaybackInvalidatedForNavigation, let cid, let variant, variant.isPlayable,
            !variant.isProgressiveFastStart
        else { return }
        let bvid = detail.bvid
        let variantID = variant.id
        trackBackgroundTask(
            Task(priority: .utility) { [weak self, variant] in
                guard let self, await self.waitForFirstFrameOrFailure(), !Task.isCancelled,
                    !self.isPlaybackInvalidatedForNavigation, self.detail.bvid == bvid, self.selectedCID == cid,
                    self.selectedPlayVariant?.id == variantID
                else { return }
                await VideoPreloadCenter.shared.warmVariant(variant, bvid: bvid, cid: cid, page: page, delay: 0.2)
            })
    }
    private func scheduleHistoryResumeWarmupInBackgroundIfNeeded(
        _ selectedVariant: PlayVariant?, cid: Int?, page: Int?, resumeTime: TimeInterval?
    ) {
        guard stablePlayerViewModel == nil, !isPlaybackInvalidatedForNavigation, let cid, let selectedVariant,
            selectedVariant.isPlayable, !selectedVariant.isProgressiveFastStart, let resumeTime, resumeTime > 0.25
        else { return }
        let bvid = detail.bvid
        let selectedVariantID = selectedVariant.id
        let startedAt = CACurrentMediaTime()
        let budget = Self.historyResumeWarmupPlayerCreationWait
        Task { @MainActor [weak self, selectedVariant] in
            let didWarm = await VideoPreloadCenter.shared.warmVariantAroundSeek(
                selectedVariant, bvid: bvid, cid: cid, page: page, playbackTime: resumeTime, timeout: budget)
            guard let self, !self.isPlaybackInvalidatedForNavigation, self.detail.bvid == bvid, self.selectedCID == cid,
                self.selectedPlayVariant?.id == selectedVariantID
            else { return }
            let elapsedMs = Int(PlayerMetricsLog.elapsedMilliseconds(since: startedAt).rounded())
            let budgetMs = Int((budget * 1000).rounded())
            PlayerMetricsLog.record(
                .manifestStage, metricsID: bvid, title: self.detail.title,
                message:
                    "historyResumeWarm=\(didWarm ? "hit" : "timeout") mode=background target=\(String(format: "%.2fs", resumeTime)) \(elapsedMs)ms budget=\(budgetMs)ms q\(selectedVariant.quality)"
            )
            guard ResourceLoadingExperiment.isFeatureEnabled(.resumePacketWarmup) else { return }
            ResourceLoadingDiagnostics.shared.record(
                didWarm ? .resumeWarmupHit : .resumeWarmupTimeout, durationMilliseconds: elapsedMs,
                details: ["budget": "\(budgetMs)ms", "quality": "q\(selectedVariant.quality)"])
        }
    }
    private func waitForStartupPackageWarmupBeforePlayerCreationIfNeeded(
        _ selectedVariant: PlayVariant?, targetVariant: PlayVariant?, cid: Int?, page: Int?
    ) async {
        guard stablePlayerViewModel == nil, !isPlaybackInvalidatedForNavigation, let cid, let selectedVariant,
            selectedVariant.isPlayable
        else { return }
        let bvid = detail.bvid
        let selectedVariantID = selectedVariant.id
        let startedAt = CACurrentMediaTime()
        let normalBudget =
            lastPlayURLSource?.localizedCaseInsensitiveContains("cache") == true
            ? Self.cachedPlayURLStartupPackageWarmupPlayerCreationWait : Self.coldStartPackageWarmupPlayerCreationWait
        let timeout = AVPlayerStartupPathOptimizationExperiment.playerCreationWarmupWait(normalBudget: normalBudget)
        guard timeout > 0 else { return }
        let result = await VideoPreloadCenter.shared.prebuildStartupPackageAndWait(
            variant: selectedVariant, targetVariant: targetVariant, bvid: bvid, cid: cid, page: page,
            durationHint: detail.duration.map(TimeInterval.init),
            cdnPreference: libraryStore.effectivePlaybackCDNPreference, timeout: timeout)
        let elapsedMs = Int(PlayerMetricsLog.elapsedMilliseconds(since: startedAt).rounded())
        guard !isPlaybackInvalidatedForNavigation, detail.bvid == bvid, selectedCID == cid,
            selectedPlayVariant?.id == selectedVariantID
        else { return }
        let codec = selectedVariant.codec?.replacingOccurrences(of: " ", with: "_") ?? "-"
        PlayerMetricsLog.record(
            .manifestStage, metricsID: bvid,
            message:
                "startupWarmWait=\(result.rawValue) mode=immediateCreate \(elapsedMs)ms budget=\(Int((timeout * 1000).rounded()))ms codec=\(codec)"
        )
    }
    private func scheduleAutomaticCDNRecommendationAfterFirstFrameIfNeeded(variant: PlayVariant?, cid: Int?, page: Int?)
    {
        guard libraryStore.playbackCDNPreference == .automatic, let cid, let variant,
            !isPlaybackInvalidatedForNavigation
        else { return }
        var urls = [variant.videoURL, variant.audioURL].compactMap { $0 }
        for stream in [variant.videoStream, variant.audioStream].compactMap({ $0 }) {
            if let base = URL(string: stream.baseURL) { urls.append(base) }
            urls += stream.backupPlayURLs
        }
        var seen = Set<String>()
        let playbackURLs = urls.filter { seen.insert($0.absoluteString).inserted }
        guard !playbackURLs.isEmpty else { return }
        let bvid = detail.bvid
        trackBackgroundTask(
            Task(priority: .utility) { [weak self] in
                guard let self, await self.waitForHealthyBufferAfterFirstFrame(), !Task.isCancelled,
                    !self.isPlaybackInvalidatedForNavigation, self.detail.bvid == bvid, self.selectedCID == cid,
                    self.selectedPageNumber == page, self.libraryStore.playbackCDNPreference == .automatic
                else { return }
                PlayerMetricsLog.signpostEvent(
                    "VideoDetailCDNRecommendation", message: "postFirstFrame bvid=\(bvid) cid=\(cid)")
                PlaybackCDNProbeCoordinator.shared.refreshAfterSuccessfulPlaybackIfNeeded(
                    libraryStore: self.libraryStore, playbackURLs: playbackURLs)
            })
    }
    private func playURLLoadedMessage(source: String, data: PlayURLData, note: String? = nil, error: Error? = nil)
        -> String
    {
        let playable = playVariants(from: data).filter(\.isPlayable)
        var parts = [
            "source=\(diagnosticToken(source))", "variants=\(playable.count)",
            "qualities=\(Self.qualitySummary(playable))",
            "cdn=\(diagnosticToken(libraryStore.effectivePlaybackCDNPreference.rawValue))",
            "forceHardware=\(libraryStore.forceHardwareDecodeEnabled ? "true" : "false")",
        ]
        if let note, !note.isEmpty { parts.append("note=\(diagnosticToken(note))") }
        if let error { parts.append("error=\(diagnosticToken(error.localizedDescription))") }
        return parts.joined(separator: " ")
    }
    func codecUnavailableMessage() -> String {
        if libraryStore.forceHardwareDecodeEnabled { return "当前视频没有可播放的硬解或单流播放地址，可切换编码后重试。" }
        return libraryStore.videoCodecPreference.forcedUnavailableMessage ?? "当前视频没有可硬解的播放地址，可稍后重试或调整播放设置。"
    }
    private func resetPlayURLStateForFailure(_ message: String) {
        pendingVideoListenPlaybackIntent = nil
        currentPlayURLData = nil
        clearVideoListenAudioVariants()
        playVariants = []
        selectedPlayVariant = nil
        playURLElapsedMilliseconds = elapsedMilliseconds(since: playURLLoadStartTime)
        playURLState = .failed(message)
    }
    private func handlePlayURLLoadingError(
        _ error: Error, cid: Int, page: Int?, mode: VideoDetailPlayURLLoadMode,
        deferredPlayableFallback: VideoDetailPlayURLFallback?
    ) async -> String {
        if Task.isCancelled || Self.isExpectedPlayURLCancellation(error) { return "bvid=\(detail.bvid) cancelled" }
        let load = currentPlaybackLoad
        let bvid = detail.bvid
        func isCurrent() -> Bool { isCurrentPlaybackLoad(load, cid: cid, page: page) }
        guard isCurrent() else { return "bvid=\(bvid) invalidated" }
        if mode.allowsNetworkFailureCacheFallback {
            if let fallback = deferredPlayableFallback {
                return await applyPlayableFallbackPlayURLData(
                    fallback.data, error: error, cid: cid, page: page, source: fallback.source,
                    note: "networkFailureDeferredCache",
                    signpostMessage: "bvid=\(detail.bvid) deferred cache after failure")
            }
            let stale = await VideoPreloadCenter.shared.cachedPlayablePlayURL(
                for: detail.bvid, cid: cid, page: page, preferredQuality: nil)
            guard isCurrent() else { return "bvid=\(bvid) invalidated" }
            if let stale, isPlayablePlayURLData(stale) {
                return await applyPlayableFallbackPlayURLData(
                    stale, error: error, cid: cid, page: page, source: "stalePlayableCacheAfterNetworkFailure",
                    note: "networkFailureStaleCache", playbackFallbackMessage: "播放地址接口临时失败，已使用上次可播放线路",
                    signpostMessage: "bvid=\(detail.bvid) stale playable cache after failure")
            }
            let memory = await api.cachedPlayablePlayURLFallback(bvid: bvid, cid: cid)
            guard isCurrent() else { return "bvid=\(bvid) invalidated" }
            if let memory, isPlayablePlayURLData(memory) {
                return await applyPlayableFallbackPlayURLData(
                    memory, error: error, cid: cid, page: page, source: "memoryPlayableCacheAfterNetworkFailure",
                    note: "networkFailureMemoryCache", playbackFallbackMessage: "播放地址接口临时失败，已使用内存可播放线路",
                    signpostMessage: "bvid=\(detail.bvid) memory playable cache after failure")
            }
        }
        if await recoverPlayURLAfterFailure(error, cid: cid, page: page) {
            return "bvid=\(detail.bvid) recovered after failure"
        }
        guard isCurrent() else { return "bvid=\(bvid) invalidated" }
        let showsCodecUnavailable: Bool = {
            guard
                libraryStore.forceHardwareDecodeEnabled
                    || libraryStore.videoCodecPreference.forcedUnavailableMessage != nil,
                let apiError = error as? BiliAPIError
            else { return false }
            switch apiError {
            case .emptyPlayURL, .unsupportedHardwarePlayback: return true
            default: return false
            }
        }()
        resetPlayURLStateForFailure(showsCodecUnavailable ? codecUnavailableMessage() : error.localizedDescription)
        return "bvid=\(detail.bvid) failed \(error.localizedDescription)"
    }
    private func applyPlayableFallbackPlayURLData(
        _ data: PlayURLData, error: Error, cid: Int, page: Int?, source: String, note: String,
        playbackFallbackMessage message: String? = nil, signpostMessage: String
    ) async -> String {
        guard isCurrentPlaybackContext(bvid: detail.bvid, cid: cid, page: page) else {
            return "bvid=\(detail.bvid) fallback aborted"
        }
        cancelStartupPlayURLTask()
        PlayerMetricsLog.record(
            .playURLLoaded, metricsID: detail.bvid, title: detail.title,
            message: playURLLoadedMessage(source: source, data: data, note: note, error: error))
        let load = currentPlaybackLoad
        await applyPlayURLData(data, cid: cid, page: page, source: source)
        if let message, isCurrentPlaybackLoad(load, cid: cid, page: page) {
            playbackFallbackMessage = message
        }
        return signpostMessage
    }
    private func recoverPlayURLAfterFailure(_ error: Error, cid: Int, page: Int?) async -> Bool {
        let load = currentPlaybackLoad
        let bvid = detail.bvid
        func isCurrent() -> Bool { isCurrentPlaybackLoad(load, cid: cid, page: page) }
        guard isCurrent() else { return false }
        let message = error.localizedDescription
        if case BiliAPIError.api(let code, _) = error, code == -351 {
            PlayerMetricsLog.record(
                .network, metricsID: detail.bvid, title: detail.title,
                message: "skip immediate retry after rate limit \(message)")
            playbackFallbackMessage = "播放接口被临时限制，请稍后重试"
            return false
        }
        PlayerMetricsLog.record(
            .network, metricsID: detail.bvid, title: detail.title, message: "retry after failure \(message)")
        await PlayURLCache.shared.invalidate(bvid: bvid)
        guard isCurrent() else { return false }
        await VideoPreloadCenter.shared.invalidatePlayURLCache(for: bvid)
        guard isCurrent() else { return false }
        await api.clearCachedPlayURLFailures(bvid: bvid)
        guard isCurrent() else { return false }
        cancelStartupPlayURLTask()
        do {
            let startupData: PlayURLData
            do {
                startupData = try await fetchPlayURLWithTimeout(timeout: playURLRecoveryTimeoutNanoseconds) { [self] in
                    try await startupPlayURL(bvid: detail.bvid, cid: cid, page: page)
                }
            } catch {
                guard isCurrent() else { return false }
                if let timeoutError = error as? VideoDetailLoadTimeoutError, case .playURL = timeoutError {
                    cancelStartupPlayURLTask()
                }
                throw error
            }
            guard isCurrent() else { return false }
            if await applyRecoveredPlayURLData(startupData, cid: cid, page: page, source: "startupRecovery") {
                return true
            }
        } catch {
            guard !Task.isCancelled else { return false }
            PlayerMetricsLog.record(
                .failed, metricsID: detail.bvid, title: detail.title,
                message: "startupPlayURLRecovery failed \(error.localizedDescription)")
        }
        guard isCurrent() else { return false }
        await api.clearCachedPlayURLFailures(bvid: bvid)
        guard isCurrent() else { return false }
        cancelStartupPlayURLTask()
        do {
            let fullData = try await fetchPlayURLWithTimeout(timeout: playURLFullRecoveryTimeoutNanoseconds) { [self] in
                if detail.isPGCEpisode {
                    do {
                        return try await api.fetchPgcPlayURL(
                            bvid: detail.bvid, cid: cid, seasonID: detail.pgcSeasonID, epID: detail.pgcEpisodeID,
                            preferredQuality: adaptiveStartupPreferredQuality)
                    } catch { guard !Task.isCancelled else { throw error } }
                }
                return try await api.fetchPlayURL(
                    bvid: detail.bvid, cid: cid, page: page, preferredQuality: adaptiveStartupPreferredQuality)
            }
            guard isCurrent() else { return false }
            if await applyRecoveredPlayURLData(fullData, cid: cid, page: page, source: "networkRecovery") {
                return true
            }
            throw BiliAPIError.emptyPlayURL
        } catch {
            guard !Task.isCancelled else { return false }
            PlayerMetricsLog.record(
                .failed, metricsID: detail.bvid, title: detail.title,
                message: "playURLRecovery failed \(error.localizedDescription)")
            return false
        }
    }
    private func applyRecoveredPlayURLData(_ data: PlayURLData, cid: Int, page: Int?, source: String) async -> Bool {
        guard isPlayablePlayURLData(data), isCurrentPlaybackContext(bvid: detail.bvid, cid: cid, page: page) else {
            return false
        }
        let load = currentPlaybackLoad
        await VideoPreloadCenter.shared.store(
            data, bvid: detail.bvid, cid: cid, page: page, preferredQuality: adaptiveStartupPreferredQuality,
            targetPreferredQuality: targetPlaybackPreferredQuality,
            cdnPreference: libraryStore.effectivePlaybackCDNPreference, warmsMedia: false, mediaWarmupDelay: 0)
        guard isCurrentPlaybackLoad(load, cid: cid, page: page) else { return false }
        PlayerMetricsLog.record(
            .playURLLoaded, metricsID: detail.bvid, title: detail.title,
            message: playURLLoadedMessage(source: source, data: data, note: "recovered"))
        await applyPlayURLData(data, cid: cid, page: page, source: source)
        return selectedPlayVariant?.isPlayable == true || playURLState == .loaded
    }
    func startupPlayURLForDefaultQuality(bvid: String, cid: Int, page: Int?) async throws -> PlayURLData {
        do {
            return try await fetchPlayURLWithTimeout(timeout: playURLLoadTimeoutNanoseconds) { [self] in
                try await startupPlayURL(bvid: bvid, cid: cid, page: page)
            }
        } catch {
            if let timeoutError = error as? VideoDetailLoadTimeoutError, case .playURL = timeoutError {
                cancelStartupPlayURLTask()
            }
            throw error
        }
    }
    func fetchStartupPlayURL(bvid: String, cid: Int, page: Int?, requestLease: StartupPlayURLRequestLease? = nil)
        async throws -> PlayURLData
    {
        if detail.isPGCEpisode {
            do {
                return try await api.fetchPgcPlayURL(
                    bvid: bvid, cid: cid, seasonID: detail.pgcSeasonID, epID: detail.pgcEpisodeID,
                    preferredQuality: adaptiveStartupPreferredQuality)
            } catch { guard !Task.isCancelled else { throw error } }
        }
        return try await api.fetchStartupPlayURL(
            bvid: bvid, cid: cid, page: page, preferredQuality: adaptiveStartupPreferredQuality,
            requestLease: requestLease, requestSource: .foreground)
    }
    func fetchPlayURLWithTimeout(
        timeout: UInt64, operation: @escaping @MainActor @Sendable () async throws -> PlayURLData
    ) async throws -> PlayURLData {
        try await withThrowingTaskGroup(of: PlayURLData.self) { group -> PlayURLData in
            group.addTask(priority: .userInitiated) { try await operation() }
            group.addTask(priority: .utility) {
                try await Task.sleep(nanoseconds: timeout)
                throw VideoDetailLoadTimeoutError.playURL
            }
            guard let result = try await group.next() else { throw VideoDetailLoadTimeoutError.playURL }
            group.cancelAll()
            return result
        }
    }
    func cancelStartupPlayURLTask() {
        startupPlayURLRequestLease?.invalidate()
        startupPlayURLTask?.cancel()
        startupPlayURLTask = nil
        startupPlayURLTaskKey = nil
        startupPlayURLRequestLease = nil
        advanceStartupPlayURLGeneration()
    }
    func startupPlayURL(bvid: String, cid: Int, page: Int?) async throws -> PlayURLData {
        let key = [
            bvid, String(cid), page.map(String.init) ?? "-", "q\(adaptiveStartupPreferredQuality ?? 0)",
            libraryStore.playbackStreamSourcePreference.cachePlatform,
        ].joined(separator: "|")
        if startupPlayURLTaskKey == key, let startupPlayURLTask {
            let data = try await waitForStartupPlayURLTask(startupPlayURLTask, requestLease: startupPlayURLRequestLease)
            guard isCurrentPlaybackContext(bvid: bvid, cid: cid, page: page),
                StartupPlayURLFeedbackEligibility.allows(startupPlayURLRequestLease)
            else { throw CancellationError() }
            return data
        }
        startupPlayURLRequestLease?.invalidate()
        startupPlayURLTask?.cancel()
        let startupGeneration = advanceStartupPlayURLGeneration()
        let requestLease = StartupPlayURLRequestLease()
        let task = Task(priority: .userInitiated) { [weak self] in
            guard let self, self.isCurrentPlaybackContext(bvid: bvid, cid: cid, page: page),
                self.startupPlayURLGeneration == startupGeneration, requestLease.isActive
            else { throw CancellationError() }
            let data = try await self.fetchStartupPlayURL(bvid: bvid, cid: cid, page: page, requestLease: requestLease)
            try Task.checkCancellation()
            guard self.isCurrentPlaybackContext(bvid: bvid, cid: cid, page: page),
                self.startupPlayURLGeneration == startupGeneration, requestLease.isActive
            else { throw CancellationError() }
            return data
        }
        startupPlayURLTask = task
        startupPlayURLTaskKey = key
        startupPlayURLRequestLease = requestLease
        defer {
            if startupPlayURLTaskKey == key, startupPlayURLGeneration == startupGeneration {
                startupPlayURLTask = nil
                startupPlayURLTaskKey = nil
                startupPlayURLRequestLease = nil
            }
        }
        let data = try await waitForStartupPlayURLTask(task, requestLease: requestLease)
        guard isCurrentPlaybackContext(bvid: bvid, cid: cid, page: page), startupPlayURLGeneration == startupGeneration,
            requestLease.isActive
        else { throw CancellationError() }
        return data
    }
    private func waitForStartupPlayURLTask(_ task: Task<PlayURLData, Error>, requestLease: StartupPlayURLRequestLease?)
        async throws -> PlayURLData
    {
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            requestLease?.invalidate()
            task.cancel()
        }
    }
    nonisolated static func isExpectedPlayURLCancellation(_ error: Error) -> Bool {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return true }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }
}
