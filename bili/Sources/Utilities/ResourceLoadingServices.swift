import Foundation

nonisolated struct ResourceCacheSummary: Sendable {
    let playURL: PlayURLCacheStatistics
    let image: RemoteImageCacheStatistics
    let api: URLCacheStatistics
    let apiMemory: BiliAPIResponseMemoryCacheStatistics
    let videoRangeMedia: VideoRangeCacheStatistics
    let progressiveMedia: ProgressiveMediaCacheStatistics
    let danmakuSegments: TimedResourceCacheStatistics
    var diskBytes: Int {
        [image.diskUsage, api.diskUsage, videoRangeMedia.estimatedBytes].reduce(0) { $0 + max(0, $1) }
    }
    var estimatedMemoryBytes: Int {
        [apiMemory.estimatedBytes, progressiveMedia.estimatedBytes, danmakuSegments.estimatedBytes].reduce(0) {
            $0 + max(0, $1)
        }
    }
    var managedBytes: Int { diskBytes + estimatedMemoryBytes }
}

nonisolated enum ResourceCacheLimitSettings {
    static let isEnabledKey = "ResourceCacheLimitSettings.isEnabled"
    static let megabytesKey = "ResourceCacheLimitSettings.limitMegabytes"
    static let defaultIsEnabled = true
    static let defaultLimitMegabytes = 1024
    static let minimumLimitMegabytes = 256
    static let maximumLimitMegabytes = 4096
    static let limitMegabytePresets = [256, 512, 1024, 2048, 4096]
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: isEnabledKey) as? Bool ?? defaultIsEnabled }
    static var limitMegabytes: Int {
        let stored = UserDefaults.standard.integer(forKey: megabytesKey)
        return normalizedLimitMegabytes(stored > 0 ? stored : defaultLimitMegabytes)
    }
    static var limitBytes: Int? { isEnabled ? limitMegabytes * 1024 * 1024 : nil }
    static func clampedMegabytes(_ value: Int) -> Int { normalizedLimitMegabytes(value) }
    static func normalizedLimitMegabytes(_ value: Int) -> Int {
        let clampedValue = min(max(value, minimumLimitMegabytes), maximumLimitMegabytes)
        return limitMegabytePresets.min { abs($0 - clampedValue) < abs($1 - clampedValue) } ?? defaultLimitMegabytes
    }
}

actor ResourceCacheAutoTrimCoordinator {
    static let shared = ResourceCacheAutoTrimCoordinator()
    private var scheduledTask: Task<Void, Never>?
    func scheduleIfNeeded() {
        guard ResourceCacheLimitSettings.isEnabled, scheduledTask == nil else { return }
        scheduledTask = Task(priority: .utility) {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            await ResourceCacheCenter.enforceConfiguredLimit()
            await ResourceCacheAutoTrimCoordinator.shared.finishScheduledTask()
        }
    }
    func finishScheduledTask() { scheduledTask = nil }
}

nonisolated enum ResourceCacheAutoTrim {
    static func schedule() {
        guard ResourceCacheLimitSettings.isEnabled else { return }
        Task(priority: .utility) { await ResourceCacheAutoTrimCoordinator.shared.scheduleIfNeeded() }
    }
}

nonisolated enum ResourceCacheCenter {
    static func summary() async -> ResourceCacheSummary {
        await RemoteImageCache.shared.applyAdaptiveBudget()
        async let playURL = PlayURLCache.shared.statistics()
        async let image = RemoteImageCache.shared.statistics()
        async let apiMemory = BiliAPIResponseMemoryCache.shared.statistics()
        async let videoRangeMedia = VideoRangeCache.shared.statistics()
        async let progressiveMedia = ProgressiveMediaSegmentCache.shared.statistics()
        async let danmakuSegments = DanmakuResourceCache.shared.statistics()
        return await ResourceCacheSummary(
            playURL: playURL, image: image, api: BiliURLSessionFactory.apiCacheStatistics(), apiMemory: apiMemory,
            videoRangeMedia: videoRangeMedia, progressiveMedia: progressiveMedia, danmakuSegments: danmakuSegments)
    }
    @discardableResult static func enforceConfiguredLimit() async -> ResourceCacheSummary {
        guard let limitBytes = ResourceCacheLimitSettings.limitBytes else { return await summary() }
        var current = await summary()
        guard current.managedBytes > limitBytes else { return current }
        let videoRangeTarget = max(0, current.videoRangeMedia.estimatedBytes - (current.managedBytes - limitBytes))
        if videoRangeTarget < current.videoRangeMedia.estimatedBytes {
            await VideoRangeCache.shared.trim(to: Int64(videoRangeTarget))
            current = await summary()
            guard current.managedBytes > limitBytes else { return current }
        }
        let evictionSteps: [@Sendable () async -> Void] = [
            clearProgressiveMedia, { await clearImages(includeDisk: true) }, clearAPI, clearDanmakuSegments,
                clearPlayURL,
        ]
        for step in evictionSteps {
            await step()
            current = await summary()
            if current.managedBytes <= limitBytes { return current }
        }
        return current
    }
    static func clearPlayURL() async {
        await PlayURLCache.shared.clearMemoryCache()
        await VideoPreloadCenter.shared.clearPlayURLCache()
    }
    static func clearPlaybackPerformanceTestCache(bvid: String, mediaURLs: Set<String>, api: BiliAPIClient? = nil) async
    {
        var resolvedMediaURLs = mediaURLs
        resolvedMediaURLs.formUnion(await PlayURLCache.shared.mediaURLs(for: bvid))
        resolvedMediaURLs.formUnion(await VideoPreloadCenter.shared.performanceTestMediaURLs(for: bvid))
        await api?.clearPlaybackPerformanceTestState(bvid: bvid)
        await PlayURLCache.shared.invalidate(bvid: bvid)
        await VideoPreloadCenter.shared.invalidatePerformanceTestCaches(for: bvid)
        await BiliAPIResponseMemoryCache.shared.invalidate(bvid: bvid)
        await ProgressiveMediaSegmentCache.shared.invalidate(urls: resolvedMediaURLs)
        await VideoRangeCache.shared.invalidate(urls: resolvedMediaURLs)
        await LocalHLSBridge.clearWarmupCache(for: resolvedMediaURLs)
    }
    static func clearImages(includeDisk: Bool) async {
        await RemoteImageCache.shared.clearMemoryCache(cancelInFlight: true)
        await MainActor.run { RemoteImageDisplayMemoryCache.shared.clear() }
        if includeDisk { await RemoteImageCache.shared.clearDiskCache() }
    }
    static func clearAPI() async {
        BiliURLSessionFactory.clearAPIURLCache()
        // The shared response cache also clears decoded objects, disk responses and comment pages.
        await BiliAPIResponseMemoryCache.shared.clear()
    }
    static func clearDanmakuSegments() async { await DanmakuResourceCache.shared.clear() }
    static func clearProgressiveMedia() async {
        await ProgressiveMediaSegmentCache.shared.clear()
        await VideoRangeCache.shared.clear()
    }
    static func evictMemoryCachesForPressure() async {
        await MainActor.run {
            RemoteImageDisplayMemoryCache.shared.clear()
            BiliEmoteMemoryCache.clear()
        }
        AvatarRemoteImageURLCache.clear()
        BiliURLSessionFactory.clearAPIMemoryCache()
        await RemoteImageCache.shared.clearMemoryCache(cancelInFlight: false)
        await BiliAPIResponseMemoryCache.shared.clearMemoryOnly()
        await ProgressiveMediaSegmentCache.shared.clear()
        await DanmakuResourceCache.shared.evictMemoryForPressure()
        await VideoRangeCache.shared.clearHotMemoryCache()
        await PlayURLCache.shared.clearMemoryCache()
        await VideoPreloadCenter.shared.evictMemoryCachesForPressure()
        await HLSRenditionCache.shared.clearMemoryOnly()
        await HLSBridgeRoutePlanCache.shared.clearMemoryOnly()
    }
    static func clearAll() async {
        await clearPlayURL()
        await clearImages(includeDisk: true)
        await clearAPI()
        await clearProgressiveMedia()
        await clearDanmakuSegments()
    }
}
