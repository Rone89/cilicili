import AVFoundation
import Foundation
import OSLog
import QuartzCore
import os

extension VideoPreloadCenter {
    @discardableResult func warmVariantAndWait(_ variant: PlayVariant, bvid: String, timeout: TimeInterval = 1.2) async
        -> Bool {
        guard let source = PlayableMediaWarmupSource(variant: variant) else { return false }
        return await runTimedMediaWarmup(
            key: "manual|\(bvid)|\(variant.quality)|\(source.identity)", timeout: timeout,
            operation: { await Self.warmPlayableMedia(source, bvid: bvid) })
    }
    @discardableResult func warmVariantAndWaitCached(
        _ variant: PlayVariant, bvid: String, cid: Int, page: Int?, delay: TimeInterval = 0, timeout: TimeInterval = 1.2
    ) async -> Bool {
        guard let source = PlayableMediaWarmupSource(variant: variant) else { return false }
        let key = "\(cacheKey(bvid: bvid, cid: cid, page: page))|variant|\(variant.quality)|\(source.identity)"
        trimExpiredMediaWarmups()
        if mediaWarmupCache[key] != nil { return true }
        if mediaWarmupTasks[key] == nil { scheduleMediaWarmup(source, bvid: bvid, key: key, delay: delay) }
        guard let task = mediaWarmupTasks[key],
            await PendingTaskDeadline.finishes(task, within: UInt64(max(timeout, 0) * 1_000_000_000))
        else { return false }
        return mediaWarmupCache[key] != nil
    }
    func warmVariant(_ variant: PlayVariant, bvid: String, cid: Int, page: Int?, delay: TimeInterval = 0) {
        guard let source = PlayableMediaWarmupSource(variant: variant) else { return }
        let key = "\(cacheKey(bvid: bvid, cid: cid, page: page))|variant|\(variant.quality)|\(source.identity)"
        scheduleMediaWarmup(source, bvid: bvid, key: key, delay: delay)
    }
    func waitForStartupPackageWarmup(bvid: String, cid: Int, page: Int?, preferredQuality: Int?,
        targetPreferredQuality: Int?, cdnPreference: PlaybackCDNPreference, timeout: TimeInterval
    ) async -> VideoStartupPackageWarmupWaitResult {
        trimExpiredMediaWarmups()
        let candidateKeys = startupPackageWarmupCandidateKeys(
            bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality,
            targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference)
        if isAnyMediaWarmupCached(candidateKeys) { return .ready }
        guard let warmupMatch = startupPackageWarmupTask(candidateKeys: candidateKeys, bvid: bvid) else {
            return .missing
        }
        #if DEBUG
            if !candidateKeys.contains(warmupMatch.key), let requestedKey = candidateKeys.first {
                let requested = requestedKey.split(separator: "|")
                let matched = warmupMatch.key.split(separator: "|")
                func part(_ items: [Substring], _ idx: Int) -> String {
                    items.indices.contains(idx) ? String(items[idx]) : "-"
                }
                await PlayerMetricsLog.record(
                    .manifestStage, metricsID: bvid, message: [
                        "startupWarmupLooseJoin", "requestedCID=\(part(requested, 1))",
                        "matchedCID=\(part(matched, 1))", "requestedQ=\(part(requested, 3))",
                        "matchedQ=\(part(matched, 3))", "requestedCodec=\(part(requested, 4))",
                        "matchedCodec=\(part(matched, 4))",
                        "requestedTarget=\(requested.first { $0.hasPrefix("targetq") }.map(String.init) ?? "-")",
                        "matchedTarget=\(matched.first { $0.hasPrefix("targetq") }.map(String.init) ?? "-")",
                    ].joined(separator: " "))
            }
        #endif
        let timeoutSeconds = max(timeout, 0)
        guard timeoutSeconds > 0 else { return .deferred }
        guard await PendingTaskDeadline.finishes(
            warmupMatch.task, within: UInt64((timeoutSeconds * 1_000_000_000).rounded()))
        else { return .timeout }
        trimExpiredMediaWarmups()
        return isAnyMediaWarmupCached(Array(Set(candidateKeys + [warmupMatch.key]))) ? .ready : .missing
    }
    func prebuildStartupPackageAndWait(variant: PlayVariant, targetVariant: PlayVariant?, bvid: String, cid: Int,
        page: Int?, durationHint: TimeInterval?, cdnPreference: PlaybackCDNPreference, timeout: TimeInterval
    ) async -> VideoStartupPackageWarmupWaitResult {
        guard variant.isPlayable, let source = PlayableMediaWarmupSource(variant: variant) else { return .missing }
        let preferredQuality = variant.quality
        let targetPreferredQuality = targetVariant?.quality ?? variant.quality
        let key = startupWarmupKey(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality,
            targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference, routePlanOnly: false)
        trimExpiredMediaWarmups()
        if mediaWarmupCache[key] != nil {
            await PlayerMetricsLog.record(
                .manifestStage, metricsID: bvid, message:
                    "startupPrebuild=hit variant=q\(variant.quality) targetQ=q\(targetPreferredQuality) cdnPreference=\(cdnPreference.cacheKey) key=exact"
            )
            return .ready
        }
        let didCreateWarmup: Bool
        if mediaWarmupTasks[key] == nil {
            guard reserveMediaWarmupSlot(key: key, bvid: bvid, countsAgainstFullBudget: true) else { return .missing }
            didCreateWarmup = true
            mediaWarmupTasks[key] = Task(priority: .userInitiated) {
                async let prebuild = Self.prebuildPlayableManifest(
                    source, bvid: bvid, durationHint: durationHint, cdnPreference: cdnPreference, buildsBridge: true,
                    waitsForDemuxWarmup: false)
                async let packets = Self.warmStartupPackets(source, bvid: bvid, cdnPreference: cdnPreference)
                let (didPrebuild, packetWarmup) = await (prebuild, packets)
                let didWarmPackets = packetWarmup.isReady
                let didComplete = didPrebuild && didWarmPackets
                if didComplete { self.markMediaWarmupReady(key) }
                await PlayerMetricsLog.record(.manifestStage, metricsID: bvid,
                    message: "startupPrebuild=\(didPrebuild ? "ready" : "skip") variant=q\(variant.quality)")
                await PlayerMetricsLog.record(
                    .manifestStage, metricsID: bvid, message:
                        "startupRanges=\(didWarmPackets ? "ready" : "skip") packets=\(packetWarmup.diagnosticState) variant=q\(variant.quality)"
                )
                self.finishMediaWarmup(key, didWarm: didComplete)
            }
        } else { didCreateWarmup = false }
        let effectiveTimeout =
            didCreateWarmup ? timeout : Self.joinedStartupPackageWarmupWait(for: variant, requestedTimeout: timeout)
        await PlayerMetricsLog.record(
            .manifestStage, metricsID: bvid, message: [
                "startupPrebuild=\(didCreateWarmup ? "queued" : "join")", "variant=q\(variant.quality)",
                "targetQ=q\(targetPreferredQuality)", "cdnPreference=\(cdnPreference.cacheKey)", "key=exact",
                "wait=\(Int((effectiveTimeout * 1000).rounded()))ms", ].joined(separator: " "))
        return await waitForStartupPackageWarmup(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality,
            targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference, timeout: effectiveTimeout)
    }
    @discardableResult func warmVariantAroundSeek(_ variant: PlayVariant, bvid: String, cid: Int, page: Int?,
        playbackTime: TimeInterval, timeout: TimeInterval = 0.9) async -> Bool {
        guard let source = PlayableMediaWarmupSource(variant: variant), playbackTime.isFinite, playbackTime > 0 else {
            return false
        }
        let seekBucket = Int(max(0, playbackTime) / 30)
        let key =
            "\(cacheKey(bvid: bvid, cid: cid, page: page))|seek|\(seekBucket)|\(variant.quality)|\(source.identity)"
        trimExpiredMediaWarmups()
        if mediaWarmupCache[key] != nil { return true }
        return await runTimedMediaWarmup(
            key: key, timeout: timeout,
            operation: { await Self.warmPlayableMedia(source, bvid: bvid, around: playbackTime) })
    }
    func runTimedMediaWarmup(key: String, timeout: TimeInterval,
        operation: @escaping @Sendable () async -> Bool) async -> Bool {
        let warmupTask = Task(priority: .userInitiated) { await operation() }
        guard await PendingTaskDeadline.finishes(warmupTask, within: UInt64(max(timeout, 0) * 1_000_000_000)) else {
            warmupTask.cancel()
            return false
        }
        let didWarm = await warmupTask.value
        if didWarm { markMediaWarmupReady(key) }
        return didWarm
    }
    func cancelMediaWarmups(clearCache: Bool = false) {
        mediaWarmupTasks.values.forEach { $0.cancel() }
        mediaWarmupTasks.removeAll()
        mediaWarmupRecords.removeAll()
        if clearCache {
            mediaWarmupCache.removeAll()
            Task { await LocalHLSBridge.clearWarmupCache() }
        }
    }
    func cancelMediaWarmups(except video: VideoItem) {
        guard !video.bvid.isEmpty else {
            cancelMediaWarmups(clearCache: false)
            return
        }
        let keepPrefix = "\(video.bvid)|"
        let keepKey = video.cid.map { cacheKey(bvid: video.bvid, cid: $0, page: nil) }
        for (key, task) in mediaWarmupTasks where key != keepKey && !key.hasPrefix(keepPrefix) { task.cancel() }
        mediaWarmupTasks = mediaWarmupTasks.filter { $0.key == keepKey || $0.key.hasPrefix(keepPrefix) }
        mediaWarmupRecords = mediaWarmupRecords.filter { $0.key == keepKey || $0.key.hasPrefix(keepPrefix) }
    }
    func prioritizePlayback(for video: VideoItem) {
        guard !video.bvid.isEmpty else { return }
        focusedPlaybackBVID = video.bvid
        focusedPlaybackUntil = Date().addingTimeInterval(5)
        let keepPrefix = "\(video.bvid)|"
        let keepKey = video.cid.map { cacheKey(bvid: video.bvid, cid: $0, page: nil) }
        for key in Array(tasks.keys) where key != keepKey && !key.hasPrefix(keepPrefix) { cancelPlayURLTask(key) }
        for (key, task) in detailTasks where key != video.bvid {
            task.cancel()
            finishDetail(key)
        }
        for (key, task) in bvidPlayInfoTasks where !key.hasPrefix(keepPrefix) {
            task.cancel()
            finishBVIDPlayInfo(key)
        }
        cancelMediaWarmups(except: video)
        promoteStartupWarmupIfPossible(for: video)
    }
    func releasePlaybackPriority(for bvid: String) {
        guard !bvid.isEmpty, focusedPlaybackBVID == bvid else { return }
        focusedPlaybackBVID = nil
        focusedPlaybackUntil = nil
    }
    func promoteStartupWarmupIfPossible(for video: VideoItem) {
        guard let cid = video.cid else { return }
        let preferredQuality = defaultPreferredQuality
        let targetQuality = defaultTargetPreferredQuality ?? preferredQuality
        let cdn = defaultCDNPreference
        promoteCachedStartupWarmupIfPossible(bvid: video.bvid, cid: cid, page: nil, preferredQuality: preferredQuality,
            targetPreferredQuality: targetQuality, cdnPreference: cdn, source: "focusCache")
        guard let task = matchingPendingPlayURLTask(
            bvid: video.bvid, cid: cid, page: nil, preferredQuality: preferredQuality)
        else { return }
        Task(priority: .userInitiated) { [task, bvid = video.bvid] in
            guard await task.value != nil else { return }
            self.promoteCachedStartupWarmupIfPossible(
                bvid: bvid, cid: cid, page: nil, preferredQuality: preferredQuality,
                targetPreferredQuality: targetQuality, cdnPreference: cdn, source: "focusPending")
        }
    }
    func promoteCachedStartupWarmupIfPossible(
        bvid: String, cid: Int, page: Int?, preferredQuality: Int?, targetPreferredQuality: Int?,
        cdnPreference: PlaybackCDNPreference, source: String) {
        guard isFocusedPlayback(bvid),
            let data = cachedPlayablePlayURL(for: bvid, cid: cid, page: page, preferredQuality: preferredQuality)
        else { return }
        scheduleStartupPackageWarmup(data, bvid: bvid, cid: cid, preferredQuality: preferredQuality,
            targetPreferredQuality: targetPreferredQuality, page: page, cdnPreference: cdnPreference,
            mediaWarmupMode: .full, delay: 0)
        PlayerMetricsLog.logger.info(
            "playInfoStartupWarmupPromote bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) preferred=\(preferredQuality ?? 0, privacy: .public) source=\(source, privacy: .public)"
        )
        Task { @MainActor in
            PlayerMetricsLog.record(
                .manifestStage, metricsID: bvid, message: "startupPromote=\(source) q\(preferredQuality ?? 0)")
        }
    }
    var activeFullMediaWarmupCount: Int { mediaWarmupRecords.values.filter(\.countsAgainstFullBudget).count }
    func reserveMediaWarmupSlot(key: String, bvid: String, countsAgainstFullBudget: Bool) -> Bool {
        removeFinishedMediaWarmupRecords()
        guard countsAgainstFullBudget else {
            mediaWarmupRecords[key] = MediaWarmupRecord(bvid: bvid, countsAgainstFullBudget: false, startedAt: Date())
            return true
        }
        let budget = Self.mediaWarmupBudget()
        let isProtected = isFocusedPlayback(bvid)
        enforceMediaWarmupBudget(budget)
        if !isProtected && !budget.allowsBackgroundFullWarmup {
            logMediaWarmupBudgetDecision("skip", key: key, bvid: bvid, reason: budget.reason)
            return false
        }
        if activeFullMediaWarmupCount >= budget.maximumFullWarmups, isProtected {
            cancelOldestBackgroundFullWarmup(reason: "focusedPlayback")
        }
        guard activeFullMediaWarmupCount < budget.maximumFullWarmups else {
            logMediaWarmupBudgetDecision("skip", key: key, bvid: bvid, reason: "fullWarmupBudget")
            return false
        }
        mediaWarmupRecords[key] = MediaWarmupRecord(bvid: bvid, countsAgainstFullBudget: true, startedAt: Date())
        return true
    }
    func enforceMediaWarmupBudget(_ budget: MediaWarmupBudget) {
        removeFinishedMediaWarmupRecords()
        if !budget.allowsBackgroundFullWarmup {
            for (key, record) in mediaWarmupRecords
            where record.countsAgainstFullBudget && !isFocusedPlayback(record.bvid) {
                cancelMediaWarmup(key: key, reason: budget.reason)
            }
        }
        while activeFullMediaWarmupCount > budget.maximumFullWarmups {
            guard cancelOldestBackgroundFullWarmup(reason: "fullWarmupBudget") else { break }
        }
    }
    func removeFinishedMediaWarmupRecords() {
        if !mediaWarmupRecords.isEmpty {
            mediaWarmupRecords = mediaWarmupRecords.filter { mediaWarmupTasks[$0.key] != nil }
        }
    }
    @discardableResult func cancelOldestBackgroundFullWarmup(reason: String) -> Bool {
        guard let candidate = mediaWarmupRecords.filter({
            $0.value.countsAgainstFullBudget && !isFocusedPlayback($0.value.bvid)
        }).min(by: { $0.value.startedAt < $1.value.startedAt }) else { return false }
        cancelMediaWarmup(key: candidate.key, reason: reason)
        return true
    }
    func cancelMediaWarmup(key: String, reason: String) {
        mediaWarmupTasks[key]?.cancel()
        mediaWarmupTasks[key] = nil
        mediaWarmupRecords[key] = nil
        logMediaWarmupBudgetDecision("cancel", key: key, bvid: nil, reason: reason)
    }
    func scheduleStartupPackageWarmup(_ data: PlayURLData, bvid: String, cid: Int, preferredQuality: Int?,
        targetPreferredQuality: Int?, page: Int?, cdnPreference: PlaybackCDNPreference,
        mediaWarmupMode: VideoPreloadMediaWarmupMode, delay: TimeInterval = 0) {
        let routePlanOnly =
            mediaWarmupMode.isRoutePlanOnly || shouldUseRoutePlanOnlyStartupWarmup(for: bvid, delay: delay)
            || shouldDowngradeStartupWarmupToRoutePlan(bvid: bvid)
        let key = startupWarmupKey(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality,
            targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference, routePlanOnly: routePlanOnly)
        trimExpiredMediaWarmups()
        guard mediaWarmupTasks[key] == nil, mediaWarmupCache[key] == nil,
            reserveMediaWarmupSlot(key: key, bvid: bvid, countsAgainstFullBudget: !routePlanOnly)
        else { return }
        let priority: TaskPriority = delay <= 0 ? .userInitiated : .utility
        PlayerMetricsLog.logger.info(
            "playInfoStartupWarmupScheduled bvid=\(bvid, privacy: .public) mode=\(routePlanOnly ? "routePlanOnly" : "full", privacy: .public) preferred=\(preferredQuality ?? 0, privacy: .public) target=\(targetPreferredQuality ?? 0, privacy: .public) delayMs=\(Int((delay * 1000).rounded()), privacy: .public)"
        )
        mediaWarmupTasks[key] = Task(priority: priority) {
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled else {
                self.finishMediaWarmup(key, didWarm: false)
                return
            }
            let prebuildTask = Task(priority: priority) {
                await Self.prebuildPlayableManifest(data, bvid: bvid, preferredQuality: preferredQuality,
                    targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference,
                    buildsBridge: !routePlanOnly, waitsForDemuxWarmup: false)
            }
            let packetsTask: Task<HLSStartupPacketWarmupResult, Never>? = routePlanOnly ? nil
                : Task(priority: priority) {
                    await Self.warmStartupPackets(
                        data, bvid: bvid, preferredQuality: preferredQuality, cdnPreference: cdnPreference)
                }
            let didPrebuild = await prebuildTask.value
            let packetWarmup = await packetsTask?.value
            let didWarmPackets = packetWarmup?.isReady == true
            let didComplete = didPrebuild && didWarmPackets
            if didComplete { self.markMediaWarmupReady(key) }
            let packetState = routePlanOnly ? "deferred" : (packetWarmup?.diagnosticState ?? "video=skip audio=skip")
            let rangeState = didWarmPackets ? "ready" : (routePlanOnly ? "deferred" : "skip")
            await PlayerMetricsLog.record(.manifestStage, metricsID: bvid,
                message: "startupPackage routePlan=\(didPrebuild ? "ready" : "skip") ranges=\(rangeState) packets=\(packetState)"
            )
            PlayerMetricsLog.logger.info(
                "playInfoStartupWarmupComplete bvid=\(bvid, privacy: .public) mode=\(routePlanOnly ? "routePlanOnly" : "full", privacy: .public) routePlan=\(didPrebuild ? "ready" : "skip", privacy: .public) ranges=\(rangeState, privacy: .public) packets=\(packetState, privacy: .public)"
            )
            self.finishMediaWarmup(key, didWarm: didComplete)
        }
    }
    func startupWarmupKey(bvid: String, cid: Int, page: Int?, preferredQuality: Int?,
        targetPreferredQuality: Int?, cdnPreference: PlaybackCDNPreference, routePlanOnly: Bool) -> String {
        "\(cacheKey(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality))|\(routePlanOnly ? "startupRoutePlan" : "startupPackage")|targetq\(targetPreferredQuality ?? 0)|\(cdnPreference.cacheKey)"
    }
    func startupPackageWarmupCandidateKeys(bvid: String, cid: Int, page: Int?, preferredQuality: Int?,
        targetPreferredQuality: Int?, cdnPreference: PlaybackCDNPreference) -> [String] {
        var seen = Set<String>()
        return pendingCacheKeys(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality).map {
            "\($0)|startupPackage|targetq\(targetPreferredQuality ?? 0)|\(cdnPreference.cacheKey)"
        }.filter { seen.insert($0).inserted }
    }
    func startupPackageWarmupTask(candidateKeys: [String], bvid: String) -> StartupPackageWarmupTaskMatch? {
        for key in candidateKeys {
            if let task = mediaWarmupTasks[key] { return StartupPackageWarmupTaskMatch(key: key, task: task) }
        }
        return mediaWarmupTasks.first { $0.key.hasPrefix("\(bvid)|") && $0.key.contains("|startupPackage|") }.map {
            StartupPackageWarmupTaskMatch(key: $0.key, task: $0.value)
        }
    }
    func isAnyMediaWarmupCached(_ keys: [String]) -> Bool { keys.contains { mediaWarmupCache[$0] != nil } }
    struct StartupPackageWarmupTaskMatch {
        let key: String
        let task: Task<Void, Never>
    }
    struct PendingMediaWarmupRequest: Sendable {
        let targetPreferredQuality: Int?
        let cdnPreference: PlaybackCDNPreference
        let mediaWarmupMode: VideoPreloadMediaWarmupMode
        let mediaWarmupDelay: TimeInterval
    }
    func shouldUseRoutePlanOnlyStartupWarmup(for bvid: String, delay: TimeInterval) -> Bool {
        delay > 0.2 && isFocusedPlayback(bvid)
    }
    func shouldDowngradeStartupWarmupToRoutePlan(bvid: String) -> Bool {
        let budget = Self.mediaWarmupBudget()
        let isProtected = isFocusedPlayback(bvid)
        enforceMediaWarmupBudget(budget)
        if !isProtected && !budget.allowsBackgroundFullWarmup {
            logMediaWarmupBudgetDecision("downgrade", key: nil, bvid: bvid, reason: budget.reason)
            return true
        }
        if !isProtected && activeFullMediaWarmupCount >= budget.maximumFullWarmups {
            logMediaWarmupBudgetDecision("downgrade", key: nil, bvid: bvid, reason: "fullWarmupBudget")
            return true
        }
        return false
    }
    nonisolated static func joinedStartupPackageWarmupWait(
        for variant: PlayVariant, requestedTimeout: TimeInterval) -> TimeInterval {
        guard requestedTimeout > 0 else { return 0 }
        let maxWait: TimeInterval = videoCodecFamily(variant) == "av1"
            ? (PlaybackEnvironment.current.shouldPreferConservativePlayback ? 0.34 : 0.84)
            : (requestedTimeout > 0.14 ? 0.32 : 0.14)
        return min(requestedTimeout, maxWait)
    }
    func scheduleMediaWarmup(_ source: PlayableMediaWarmupSource, bvid: String, key: String,
        delay: TimeInterval = 0) {
        trimExpiredMediaWarmups()
        guard mediaWarmupTasks[key] == nil, mediaWarmupCache[key] == nil,
            reserveMediaWarmupSlot(key: key, bvid: bvid, countsAgainstFullBudget: true)
        else { return }
        let priority: TaskPriority = delay <= 0 ? .userInitiated : .utility
        mediaWarmupTasks[key] = Task(priority: priority) {
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled else {
                self.finishMediaWarmup(key, didWarm: false)
                return
            }
            let didWarm = await Self.warmPlayableMedia(source, bvid: bvid)
            self.finishMediaWarmup(key, didWarm: didWarm)
        }
    }
    nonisolated static func warmAsset(url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        let playable = (try? await asset.load(.isPlayable)) ?? false
        _ = try? await asset.load(.duration)
        return playable
    }
    nonisolated static func prebuildPlayableManifest(
        _ data: PlayURLData, bvid: String, preferredQuality: Int?, targetPreferredQuality _: Int?,
        cdnPreference: PlaybackCDNPreference, buildsBridge: Bool, waitsForDemuxWarmup: Bool = true) async -> Bool {
        guard let startupVariant = VideoPlaybackStandbyPool.selectDefaultVariant(
                from: data, preferredQuality: preferredQuality, cdnPreference: cdnPreference),
            let source = PlayableMediaWarmupSource(variant: startupVariant)
        else { return false }
        return await prebuildPlayableManifest(
            source, bvid: bvid, durationHint: data.dash?.duration.map(TimeInterval.init), cdnPreference: cdnPreference,
            buildsBridge: buildsBridge, waitsForDemuxWarmup: waitsForDemuxWarmup)
    }
    nonisolated static func bridgedTracks(_ source: PlayableMediaWarmupSource,
        cdnPreference: PlaybackCDNPreference) -> (video: HLSBridgeTrack, audio: HLSBridgeTrack)? {
        guard let vt = source.videoTrack, let at = source.audioTrack, let audioURL = source.audioURL else { return nil }
        return (
            HLSBridgeTrack(
                url: source.videoURL, fallbackURLs: vt.backupPlayURLs(cdnPreference: cdnPreference), stream: vt,
                mediaType: .video, dynamicRange: source.dynamicRange),
            HLSBridgeTrack(
                url: audioURL, fallbackURLs: at.fallbackPlayURLs(cdnPreference: cdnPreference, selectedURL: audioURL),
                stream: at, mediaType: .audio)
        )
    }
    nonisolated static func prebuildPlayableManifest(
        _ source: PlayableMediaWarmupSource, bvid: String, durationHint: TimeInterval?,
        cdnPreference: PlaybackCDNPreference, buildsBridge: Bool, waitsForDemuxWarmup: Bool = true) async -> Bool {
        guard let pair = bridgedTracks(source, cdnPreference: cdnPreference) else { return false }
        let headers = Self.httpHeaders(referer: "https://www.bilibili.com/video/\(bvid)")
        return buildsBridge ? await LocalHLSBridge.prebuildBridge(
                videoTracks: [pair.video], audioTrack: pair.audio, durationHint: durationHint, headers: headers,
                metricsID: bvid, waitsForDemuxWarmup: waitsForDemuxWarmup)
            : await LocalHLSBridge.prebuildRoutePlan(videoTracks: [pair.video], audioTrack: pair.audio,
                durationHint: durationHint, headers: headers, metricsID: bvid)
    }
    nonisolated static func warmStartupPackets(
        _ source: PlayableMediaWarmupSource, bvid: String, cdnPreference: PlaybackCDNPreference
    ) async -> HLSStartupPacketWarmupResult {
        guard let pair = bridgedTracks(source, cdnPreference: cdnPreference) else {
            return HLSStartupPacketWarmupResult(videoReady: false, audioReady: false)
        }
        return await LocalHLSBridge.warmStartupPackets(videoTrack: pair.video, audioTrack: pair.audio,
            headers: Self.httpHeaders(referer: "https://www.bilibili.com/video/\(bvid)"))
    }
    nonisolated static func warmStartupPackets(
        _ data: PlayURLData, bvid: String, preferredQuality: Int?, cdnPreference: PlaybackCDNPreference
    ) async -> HLSStartupPacketWarmupResult {
        let source = VideoPlaybackStandbyPool.selectDefaultVariant(
            from: data, preferredQuality: preferredQuality, cdnPreference: cdnPreference)
            .flatMap(PlayableMediaWarmupSource.init(variant:))
        guard let source else { return HLSStartupPacketWarmupResult(videoReady: false, audioReady: false) }
        return await warmStartupPackets(source, bvid: bvid, cdnPreference: cdnPreference)
    }
    nonisolated static func warmPlayableMedia(
        _ source: PlayableMediaWarmupSource, bvid: String, around playbackTime: TimeInterval? = nil,
        cdnPreference: PlaybackCDNPreference = .automatic) async -> Bool {
        if let videoTrack = source.videoTrack {
            let audioTrack = source.audioTrack.flatMap { track in
                source.audioURL.map {
                    HLSBridgeTrack(url: $0, fallbackURLs: track.backupPlayURLs(cdnPreference: cdnPreference),
                        stream: track, mediaType: .audio)
                }
            }
            return await LocalHLSBridge.warmup(
                videoTrack: HLSBridgeTrack(
                    url: source.videoURL, fallbackURLs: videoTrack.backupPlayURLs(cdnPreference: cdnPreference),
                    stream: videoTrack, mediaType: .video, dynamicRange: source.dynamicRange),
                audioTrack: audioTrack, headers: Self.httpHeaders(referer: "https://www.bilibili.com/video/\(bvid)"),
                around: playbackTime)
        }
        async let videoAssetWarmup = warmAsset(url: source.videoURL)
        if let audioURL = source.audioURL {
            async let audioAssetWarmup = warmAsset(url: audioURL)
            let results = await (videoAssetWarmup, audioAssetWarmup)
            return results.0 || results.1
        }
        return await videoAssetWarmup
    }
    nonisolated static func preferredPlayableVariant(in variants: [PlayVariant], preferredQuality: Int?)
        -> PlayVariant? {
        let playable = sortedPlayableVariants(variants)
        guard let preferredQuality else { return playable.first }
        if let exact = playable.first(where: { $0.satisfiesPreferredQuality(preferredQuality) }) { return exact }
        guard let idx = LibraryStore.supportedVideoQualities.firstIndex(of: preferredQuality) else { return nil }
        for quality in LibraryStore.supportedVideoQualities.dropFirst(idx + 1) {
            if let variant = playable.first(where: { $0.quality == quality }) { return variant }
        }
        return nil
    }
    nonisolated static func sortedPlayableVariants(_ variants: [PlayVariant]) -> [PlayVariant] {
        variants.filter(\.isPlayable).sorted { lhs, rhs in
            if lhs.isProgressiveFastStart != rhs.isProgressiveFastStart {
                return !lhs.isProgressiveFastStart && rhs.isProgressiveFastStart
            }
            if lhs.quality != rhs.quality { return lhs.quality > rhs.quality }
            let (lhsFPS, rhsFPS) = (playbackFrameRate(lhs), playbackFrameRate(rhs))
            return lhsFPS != rhsFPS ? lhsFPS > rhsFPS : (lhs.bandwidth ?? 0) > (rhs.bandwidth ?? 0)
        }
    }
    nonisolated static func videoCodecFamily(_ variant: PlayVariant) -> String? {
        switch variant.videoStream?.codecid {
        case 7: return "avc"
        case 12: return "hevc"
        case 13: return "av1"
        default: break
        }
        let codec = (variant.videoStream?.codecs ?? variant.codec ?? "").lowercased()
        if codec.contains("avc1") || codec.contains("avc3") { return "avc" }
        if codec.contains("hvc1") || codec.contains("hev1") || codec.contains("dvh1") || codec.contains("dvhe") {
            return "hevc"
        }
        return codec.contains("av01") ? "av1" : nil
    }
    nonisolated static func playbackFrameRate(_ variant: PlayVariant) -> Double {
        if let fps = DASHStream.numericFrameRate(from: variant.frameRate) { return fps }
        if [116, 74].contains(variant.quality) || variant.title.contains("高帧") || variant.title.contains("60")
            || variant.badge?.contains("高帧") == true || variant.badge?.contains("60") == true
        { return 60 }
        return 0
    }
    nonisolated static func qualitySummary(_ variants: [PlayVariant]) -> String {
        let summary = variants.filter(\.isPlayable).map { "\($0.quality)\($0.isProgressiveFastStart ? "p" : "d")" }
            .joined(separator: ",")
        return summary.isEmpty ? "-" : summary
    }
    nonisolated static func httpHeaders(referer: String) -> [String: String] {
        ["User-Agent": BiliURLSessionFactory.mobileUserAgent, "Referer": referer, "Origin": "https://www.bilibili.com",
            "Accept": "*/*", "Accept-Language": "zh-CN,zh;q=0.9"]
    }
}

struct PlayableMediaWarmupSource: Sendable {
    let videoURL: URL
    let audioURL: URL?
    let videoTrack, audioTrack: DASHStream?
    let dynamicRange: BiliVideoDynamicRange
    nonisolated var identity: String {
        [videoURL.absoluteString, audioURL?.absoluteString ?? "", "\(videoTrack?.id ?? 0)",
            "\(videoTrack?.bandwidth ?? 0)", videoTrack?.codecs ?? "", "\(audioTrack?.bandwidth ?? 0)",
            dynamicRange.rawValue].joined(separator: "|")
    }
    nonisolated init?(variant: PlayVariant) {
        guard let videoURL = variant.videoURL else { return nil }
        self.videoURL = videoURL
        self.audioURL = variant.audioURL
        self.videoTrack = variant.videoStream
        self.audioTrack = variant.audioStream
        self.dynamicRange = variant.dynamicRange
    }
}

