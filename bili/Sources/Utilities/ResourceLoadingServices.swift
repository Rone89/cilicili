import Foundation
import os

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

private nonisolated final class ResourceCacheLimitSettingsCache: @unchecked Sendable {
    private struct Snapshot: Sendable {
        var isEnabled: Bool
        var limitMegabytes: Int
        var isLoaded: Bool
        var generation: UInt64
    }

    private let lock = OSAllocatedUnfairLock(
        initialState: Snapshot(
            isEnabled: ResourceCacheLimitSettings.defaultIsEnabled,
            limitMegabytes: ResourceCacheLimitSettings.defaultLimitMegabytes,
            isLoaded: false,
            generation: 0))
    private var observerToken: NSObjectProtocol?

    init() {
        observerToken = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: nil
        ) { [weak self] _ in
            self?.invalidate()
        }
    }

    deinit {
        if let observerToken {
            NotificationCenter.default.removeObserver(observerToken)
        }
    }

    func invalidate() {
        lock.withLock { s in
            s.isLoaded = false
            s.generation &+= 1
        }
    }

    func current() -> (isEnabled: Bool, limitMegabytes: Int) {
        for _ in 0..<2 {
            let probe = lock.withLock { s -> (cached: (Bool, Int)?, generation: UInt64) in
                s.isLoaded ? ((s.isEnabled, s.limitMegabytes), s.generation) : (nil, s.generation)
            }
            if let cached = probe.cached {
                return cached
            }
            let defaults = UserDefaults.standard
            let enabled = defaults.object(forKey: ResourceCacheLimitSettings.isEnabledKey) as? Bool
                ?? ResourceCacheLimitSettings.defaultIsEnabled
            let storedMB = defaults.integer(forKey: ResourceCacheLimitSettings.megabytesKey)
            let normalizedMB = ResourceCacheLimitSettings.normalizedLimitMegabytes(
                storedMB > 0 ? storedMB : ResourceCacheLimitSettings.defaultLimitMegabytes)
            let committed = lock.withLock { s -> Bool in
                guard s.generation == probe.generation else { return false }
                s.isEnabled = enabled
                s.limitMegabytes = normalizedMB
                s.isLoaded = true
                return true
            }
            if committed {
                return (enabled, normalizedMB)
            }
        }
        let defaults = UserDefaults.standard
        let enabled = defaults.object(forKey: ResourceCacheLimitSettings.isEnabledKey) as? Bool
            ?? ResourceCacheLimitSettings.defaultIsEnabled
        let storedMB = defaults.integer(forKey: ResourceCacheLimitSettings.megabytesKey)
        let normalizedMB = ResourceCacheLimitSettings.normalizedLimitMegabytes(
            storedMB > 0 ? storedMB : ResourceCacheLimitSettings.defaultLimitMegabytes)
        return (enabled, normalizedMB)
    }
}

nonisolated enum ResourceCacheLimitSettings {
    static let isEnabledKey = "ResourceCacheLimitSettings.isEnabled"
    static let megabytesKey = "ResourceCacheLimitSettings.limitMegabytes"
    static let defaultIsEnabled = true
    static let defaultLimitMegabytes = 1024
    static let minimumLimitMegabytes = 256
    static let maximumLimitMegabytes = 4096
    static let limitMegabytePresets = [256, 512, 1024, 2048, 4096]
    private static let cache = ResourceCacheLimitSettingsCache()
    static var isEnabled: Bool {
        get { cache.current().isEnabled }
        set {
            UserDefaults.standard.set(newValue, forKey: isEnabledKey)
            cache.invalidate()
        }
    }
    static var limitMegabytes: Int {
        get { cache.current().limitMegabytes }
        set {
            let normalized = normalizedLimitMegabytes(newValue)
            UserDefaults.standard.set(normalized, forKey: megabytesKey)
            cache.invalidate()
        }
    }
    static var limitBytes: Int? {
        let snapshot = cache.current()
        return snapshot.isEnabled ? snapshot.limitMegabytes * 1024 * 1024 : nil
    }
    static func invalidateCache() { cache.invalidate() }
    static func clampedMegabytes(_ value: Int) -> Int { normalizedLimitMegabytes(value) }
    static func normalizedLimitMegabytes(_ value: Int) -> Int {
        let clampedValue = min(max(value, minimumLimitMegabytes), maximumLimitMegabytes)
        return limitMegabytePresets.min { abs($0 - clampedValue) < abs($1 - clampedValue) } ?? defaultLimitMegabytes
    }
}

nonisolated final class ResourceCacheAutoTrimGate: Sendable {
    private let isScheduledLock = OSAllocatedUnfairLock(initialState: false)
    private let delayNanoseconds: UInt64
    private let isEnabled: @Sendable () -> Bool
    private let action: @Sendable () async -> Void

    init(
        delayNanoseconds: UInt64 = ResourceCacheAutoTrim.coalesceWindowNanoseconds,
        isEnabled: @escaping @Sendable () -> Bool = { ResourceCacheLimitSettings.isEnabled },
        action: @escaping @Sendable () async -> Void = { _ = await ResourceCacheCenter.enforceConfiguredLimit() }
    ) {
        self.delayNanoseconds = delayNanoseconds
        self.isEnabled = isEnabled
        self.action = action
    }

    var isScheduled: Bool { isScheduledLock.withLock { $0 } }

    @discardableResult
    func schedule() -> Bool {
        guard isEnabled() else { return false }
        let acquired = isScheduledLock.withLock { scheduled -> Bool in
            guard !scheduled else { return false }
            scheduled = true
            return true
        }
        guard acquired else { return false }
        let delay = delayNanoseconds
        let checkEnabled = isEnabled
        let performAction = action
        Task(priority: .utility) { [weak self] in
            defer { self?.isScheduledLock.withLock { $0 = false } }
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard self != nil, !Task.isCancelled, checkEnabled() else { return }
            await performAction()
        }
        return true
    }
}

nonisolated enum ResourceCacheAutoTrim {
    static let coalesceWindowNanoseconds: UInt64 = 10_000_000_000
    private static let gate = ResourceCacheAutoTrimGate(delayNanoseconds: coalesceWindowNanoseconds)
    static var isScheduled: Bool { gate.isScheduled }
    static func schedule() {
        _ = gate.schedule()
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
