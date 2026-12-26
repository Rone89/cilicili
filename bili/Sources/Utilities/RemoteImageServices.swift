import AVFoundation
import Combine
import CryptoKit
import ImageIO
import OSLog
import SwiftUI
import UIKit
import os

nonisolated enum RemoteImageCachePolicy: Hashable, Sendable {
    case standard, reloadIgnoringLocalCacheData
    var requestCachePolicy: URLRequest.CachePolicy {
        self == .standard ? .returnCacheDataElseLoad : .reloadIgnoringLocalCacheData
    }
}

nonisolated enum RemoteImageLoadPriority: Sendable, Equatable {
    case visible, prefetch
    var taskPriority: TaskPriority { self == .visible ? .userInitiated : .utility }
    var networkTaskPriority: Float { self == .visible ? URLSessionTask.highPriority : 0.25 }
}

nonisolated enum RemoteImageDisplayCachePolicy: Hashable, Sendable {
    case retained, transient
    var retainsImage: Bool { self == .retained }
}

nonisolated enum RemoteImageQualityPreference: String, CaseIterable, Identifiable, Codable, Sendable {
    case automatic, dataSaver, balanced, high
    static let storageKey = "cc.bili.display.remoteImageQualityPreference.v1"
    var id: String { rawValue }
    static func effectiveMaximumPixelLength(_ requested: Int) -> Int {
        RemoteImageClarityPreset.stored().sizePreference.effectiveMaximumPixelLength(requested)
    }
    func effectiveMaximumPixelLength(_ requested: Int) -> Int {
        let requested = max(96, requested)
        let cap: Int
        switch self {
        case .automatic:
            let env = PlaybackEnvironment.current
            cap = (env.isLowPowerModeEnabled || env.isThermallyConstrained)
                ? 640 : ((env.networkClass == .wifi || env.networkClass == .unknown) ? 1280 : 760)
        case .dataSaver: cap = 560
        case .balanced: cap = 960
        case .high: cap = 2600
        }
        return min(requested, cap)
    }
    static func effectiveThumbnailSize(width: Int, height: Int) -> (width: Int, height: Int) {
        let width = max(1, width)
        let height = max(1, height)
        let maxSide = max(width, height)
        let effectiveMaxSide = effectiveMaximumPixelLength(maxSide)
        guard effectiveMaxSide < maxSide else { return (width, height) }
        let ratio = Double(effectiveMaxSide) / Double(maxSide)
        return (max(1, Int((Double(width) * ratio).rounded())), max(1, Int((Double(height) * ratio).rounded())))
    }
}

nonisolated enum RemoteImageClarityPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case automatic, dataSaver, high, original
    static let storageKey = "cc.bili.display.imageClarityPreset.v1"
    static let defaultValue: RemoteImageClarityPreset = .automatic
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: "自动"
        case .dataSaver: "省流"
        case .high: "高清"
        case .original: "原图"
        }
    }
    var detail: String {
        switch self {
        case .automatic: "按网络和电量自动调节，兼顾清晰与流量。推荐大多数情况使用。"
        case .dataSaver: "更小的图、更强的压缩，最省流量，适合流量紧张时。"
        case .high: "更大的图、更少的压缩，画面更清晰，适合 Wi-Fi。"
        case .original: "接近原图的画质，最清晰，流量和缓存占用最大。"
        }
    }
    var sizePreference: RemoteImageQualityPreference {
        switch self {
        case .automatic: .automatic
        case .dataSaver: .dataSaver
        case .high, .original: .high
        }
    }
    var quality: Int? {
        switch self {
        case .automatic: nil
        case .dataSaver: 60
        case .high: 90
        case .original: 100
        }
    }
    static func stored(in userDefaults: UserDefaults = .standard) -> RemoteImageClarityPreset {
        if userDefaults === UserDefaults.standard {
            return RemoteImageClarityPresetCache.shared.current()
        }
        return resolveStored(in: userDefaults)
    }
    fileprivate static func resolveStored(in userDefaults: UserDefaults) -> RemoteImageClarityPreset {
        if let rawValue = userDefaults.string(forKey: storageKey),
            let preset = RemoteImageClarityPreset(rawValue: rawValue)
        { return preset }
        if let legacy = userDefaults.string(forKey: RemoteImageQualityPreference.storageKey),
            let legacyPreference = RemoteImageQualityPreference(rawValue: legacy) {
            switch legacyPreference {
            case .automatic, .balanced: return .automatic
            case .dataSaver: return .dataSaver
            case .high: return .high
            }
        }
        return defaultValue
    }
}

nonisolated final class RemoteImageClarityPresetCache: @unchecked Sendable {
    static let shared = RemoteImageClarityPresetCache()
    private let cachedPreset = OSAllocatedUnfairLock<RemoteImageClarityPreset?>(initialState: nil)
    private var observer: NSObjectProtocol?
    private init() {
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: nil
        ) { [weak self] _ in
            self?.invalidate()
        }
    }
    func current() -> RemoteImageClarityPreset {
        if let cached = cachedPreset.withLock({ $0 }) { return cached }
        let resolved = RemoteImageClarityPreset.resolveStored(in: .standard)
        cachedPreset.withLock { $0 = resolved }
        return resolved
    }
    func invalidate() { cachedPreset.withLock { $0 = nil } }
}

nonisolated final class RemoteImageDecodedMemoryStore: @unchecked Sendable {
    static let shared = RemoteImageDecodedMemoryStore()
    private struct BucketEntry: Equatable {
        let pixelSize: Int
        let cacheKey: String
    }
    private struct MetadataState {
        var keys = Set<String>()
        var bucketsByIdentity: [String: [BucketEntry]] = [:]
        var sourcePixelSizes: [String: CGSize] = [:]
    }
    private let cache = NSCache<NSString, UIImage>()
    private let metadataLock = OSAllocatedUnfairLock<MetadataState>(initialState: MetadataState())
    init() {
        let initialBudget = RemoteImageAdaptiveBudget.current
        cache.countLimit = initialBudget.memoryEntryLimit
        cache.totalCostLimit = initialBudget.memoryCostLimit
    }
    var totalCostLimit: Int { cache.totalCostLimit }
    var trackedEntryCount: Int { metadataLock.withLock { $0.keys.count } }
    func applyLimits(countLimit: Int, costLimit: Int) {
        cache.countLimit = countLimit
        cache.totalCostLimit = costLimit
    }
    func image(forCacheKey key: String) -> UIImage? { cache.object(forKey: key as NSString) }
    func image(
        for url: URL, scale: CGFloat = 1, targetPixelSize: Int? = nil,
        decodePolicy: RemoteImageDecodePolicy = .standard
    ) -> UIImage? {
        let effectivePixelSize = RemoteImageDecodeSizing.effectiveTargetPixelSize(
            targetPixelSize, scale: scale, policy: decodePolicy, environment: PlaybackEnvironment.current)
        let identity = url.absoluteString.biliImageCacheIdentityURLString()
        let exactKey = "\(identity)#px=\(effectivePixelSize)"
        if let exact = cache.object(forKey: exactKey as NSString) { return exact }
        guard decodePolicy == .standard, effectivePixelSize > 0 else { return nil }
        let buckets = metadataLock.withLock { $0.bucketsByIdentity[identity] }
        guard let buckets, !buckets.isEmpty else { return nil }
        let minimumAcceptable = Int((Double(effectivePixelSize) * 0.90).rounded(.down))
        let maximumAcceptable = max(effectivePixelSize * 2, 192)
        var bestEntry: (pixelSize: Int, image: UIImage)?
        for bucket in buckets {
            guard let candidateImage = cache.object(forKey: bucket.cacheKey as NSString) else { continue }
            let qualifies: Bool
            if bucket.pixelSize == 0 {
                qualifies = effectivePixelSize <= 960
            } else {
                qualifies = bucket.pixelSize >= minimumAcceptable && bucket.pixelSize <= maximumAcceptable
            }
            guard qualifies else { continue }
            if let existing = bestEntry {
                let candidateIsAtLeastTarget = bucket.pixelSize == 0 || bucket.pixelSize >= effectivePixelSize
                let existingIsAtLeastTarget = existing.pixelSize == 0 || existing.pixelSize >= effectivePixelSize
                if candidateIsAtLeastTarget && !existingIsAtLeastTarget {
                    bestEntry = (bucket.pixelSize, candidateImage)
                } else if candidateIsAtLeastTarget == existingIsAtLeastTarget {
                    let candidateDelta = bucket.pixelSize == 0 ? Int.max : abs(bucket.pixelSize - effectivePixelSize)
                    let existingDelta = existing.pixelSize == 0 ? Int.max : abs(existing.pixelSize - effectivePixelSize)
                    if candidateDelta < existingDelta { bestEntry = (bucket.pixelSize, candidateImage) }
                }
            } else {
                bestEntry = (bucket.pixelSize, candidateImage)
            }
        }
        return bestEntry?.image
    }
    func sourcePixelSize(forIdentity identity: String) -> CGSize? {
        metadataLock.withLock { $0.sourcePixelSizes[identity] }
    }
    func store(_ image: UIImage, forCacheKey key: String, identity: String, sourcePixelSize: CGSize?) {
        let parsedPixelSize = Self.parsedPixelSize(fromCacheKey: key)
        cache.setObject(image, forKey: key as NSString, cost: image.memoryCost)
        metadataLock.withLock { state in
            if let sourcePixelSize {
                if state.sourcePixelSizes.count >= 2_048, state.sourcePixelSizes[identity] == nil {
                    state.sourcePixelSizes.removeAll(keepingCapacity: true)
                }
                state.sourcePixelSizes[identity] = sourcePixelSize
            }
            state.keys.insert(key)
            if let parsedPixelSize {
                var list = state.bucketsByIdentity[identity] ?? []
                if !list.contains(where: { $0.cacheKey == key }) {
                    list.append(BucketEntry(pixelSize: parsedPixelSize, cacheKey: key))
                    if list.count > 4 { list.removeFirst(list.count - 4) }
                    state.bucketsByIdentity[identity] = list
                }
            }
            if state.keys.count > 4_096 {
                state.keys = state.keys.filter { cache.object(forKey: $0 as NSString) != nil }
                state.bucketsByIdentity = state.bucketsByIdentity.compactMapValues { list in
                    let live = list.filter { cache.object(forKey: $0.cacheKey as NSString) != nil }
                    return live.isEmpty ? nil : live
                }
            }
        }
    }
    @discardableResult func clear() -> Int {
        cache.removeAllObjects()
        return metadataLock.withLock { state in
            let count = state.keys.count
            state.keys.removeAll()
            state.bucketsByIdentity.removeAll()
            return count
        }
    }
    static func cacheKeyString(
        for url: URL, scale: CGFloat, targetPixelSize: Int?, decodePolicy: RemoteImageDecodePolicy
    ) -> String {
        let effectivePixelSize = RemoteImageDecodeSizing.effectiveTargetPixelSize(
            targetPixelSize, scale: scale, policy: decodePolicy, environment: PlaybackEnvironment.current)
        return "\(url.absoluteString.biliImageCacheIdentityURLString())#px=\(effectivePixelSize)"
    }
    private static func parsedPixelSize(fromCacheKey key: String) -> Int? {
        guard let markerRange = key.range(of: "#px=", options: .backwards) else { return nil }
        return Int(key[markerRange.upperBound...])
    }
}

nonisolated enum RemoteImageDecodePool {
    struct ExecutionProfile: Equatable, Sendable {
        let maxConcurrentOperations: Int
        let visibleQualityOfService: QualityOfService
        let prefetchQualityOfService: QualityOfService
        static func resolved(
            for environment: PlaybackEnvironment,
            processorCount: Int = ProcessInfo.processInfo.activeProcessorCount
        ) -> ExecutionProfile {
            if environment.isLowPowerModeEnabled || environment.isThermallyConstrained {
                return ExecutionProfile(
                    maxConcurrentOperations: 2,
                    visibleQualityOfService: .utility,
                    prefetchQualityOfService: .background)
            }
            let concurrencyCap = (environment.networkClass == .wifi || environment.networkClass == .unknown) ? 6 : 4
            return ExecutionProfile(
                maxConcurrentOperations: max(2, min(processorCount, concurrencyCap)),
                visibleQualityOfService: .userInitiated,
                prefetchQualityOfService: .utility)
        }
    }
    private static let profileLock = OSAllocatedUnfairLock(
        initialState: ExecutionProfile.resolved(for: PlaybackEnvironment.current))
    private static let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "cc.bili.remote-image-decode"
        let initial = profileLock.withLock { $0 }
        q.qualityOfService = initial.visibleQualityOfService
        q.maxConcurrentOperationCount = initial.maxConcurrentOperations
        return q
    }()
    static var currentProfile: ExecutionProfile { profileLock.withLock { $0 } }
    static var currentMaxConcurrentOperationCount: Int { queue.maxConcurrentOperationCount }
    @discardableResult
    static func applyAdaptiveEnvironment(
        _ environment: PlaybackEnvironment = PlaybackEnvironment.current,
        processorCount: Int = ProcessInfo.processInfo.activeProcessorCount
    ) -> ExecutionProfile {
        let next = ExecutionProfile.resolved(for: environment, processorCount: processorCount)
        let changed = profileLock.withLock { state -> Bool in
            guard state != next else { return false }
            state = next
            return true
        }
        if changed {
            queue.maxConcurrentOperationCount = next.maxConcurrentOperations
            queue.qualityOfService = next.visibleQualityOfService
        }
        return next
    }
    static func decode(
        data: Data, scale: CGFloat, targetPixelSize: Int?, priority: RemoteImageLoadPriority
    ) async -> (image: UIImage, sourcePixelSize: CGSize?)? {
        guard !Task.isCancelled else { return nil }
        let profile = currentProfile
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let operation = BlockOperation {
                    guard !cancelled.withLock({ $0 }),
                        let decodedResult = UIImage.downsampledImageWithSourcePixelSize(
                            data: data, scale: scale, targetPixelSize: targetPixelSize)
                    else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let decoded = decodedResult.image
                    let displayImage = (decodedResult.didDecodeImmediately || decoded.hasAlphaChannel)
                        ? decoded : (decoded.preparingForDisplay() ?? decoded)
                    continuation.resume(returning: (displayImage, decodedResult.sourcePixelSize))
                }
                operation.queuePriority = priority == .visible ? .veryHigh : .normal
                operation.qualityOfService =
                    priority == .visible ? profile.visibleQualityOfService : profile.prefetchQualityOfService
                queue.addOperation(operation)
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }
    static func readAndDecodeFromDisk(
        fileURL: URL, scale: CGFloat, targetPixelSize: Int?, priority: RemoteImageLoadPriority
    ) async -> (image: UIImage, sourcePixelSize: CGSize?)? {
        guard !Task.isCancelled else { return nil }
        let profile = currentProfile
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let operation = BlockOperation {
                    guard !cancelled.withLock({ $0 }),
                        let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe), !data.isEmpty,
                        let decodedResult = UIImage.downsampledImageWithSourcePixelSize(
                            data: data, scale: scale, targetPixelSize: targetPixelSize)
                    else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let decoded = decodedResult.image
                    let displayImage = (decodedResult.didDecodeImmediately || decoded.hasAlphaChannel)
                        ? decoded : (decoded.preparingForDisplay() ?? decoded)
                    continuation.resume(returning: (displayImage, decodedResult.sourcePixelSize))
                }
                operation.queuePriority = priority == .visible ? .veryHigh : .normal
                operation.qualityOfService =
                    priority == .visible ? profile.visibleQualityOfService : profile.prefetchQualityOfService
                queue.addOperation(operation)
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }
}

nonisolated final class RemoteImageFastDiskCache: Sendable {
    static let shared = RemoteImageFastDiskCache()
    private struct Entry: Sendable {
        var bytes: Int
        var lastAccess: TimeInterval
    }
    private struct IndexState: Sendable {
        var isIndexed = false
        var entries: [String: Entry] = [:]
        var totalBytes = 0
        var capacityBytes: Int
    }
    let directoryURL: URL
    private let state: OSAllocatedUnfairLock<IndexState>
    private let ioQueue = DispatchQueue(label: "cc.bili.remote-image-fast-disk", qos: .utility)
    private let hasPreparedDirectory = OSAllocatedUnfairLock(initialState: false)
    init(
        directoryURL: URL = URL.cachesDirectory.appending(path: "BiliRemoteImageFastDisk", directoryHint: .isDirectory),
        capacityBytes: Int = 512 * 1024 * 1024
    ) {
        self.directoryURL = directoryURL
        self.state = OSAllocatedUnfairLock(initialState: IndexState(capacityBytes: max(capacityBytes, 16 * 1024 * 1024)))
        ioQueue.async { [weak self] in self?.buildInitialIndex() }
    }
    var currentDiskUsage: Int { state.withLock(\.totalBytes) }
    func updateCapacity(_ capacityBytes: Int) {
        let clamped = max(capacityBytes, 16 * 1024 * 1024)
        let needsTrim = state.withLock { s -> Bool in
            s.capacityBytes = clamped
            return s.isIndexed && s.totalBytes > clamped + 32 * 1024 * 1024
        }
        if needsTrim { ioQueue.async { [weak self] in self?.trimIfNeededOnIOQueue(targetBytes: clamped) } }
    }
    func existingFileURL(forIdentity identity: String) -> URL? {
        let fileKey = Self.fileKey(for: identity)
        let now = CACurrentMediaTime()
        let lookup: (indexed: Bool, found: Bool) = state.withLock { s in
            if s.entries[fileKey] != nil {
                s.entries[fileKey]?.lastAccess = now
                return (s.isIndexed, true)
            }
            return (s.isIndexed, false)
        }
        if lookup.found { return directoryURL.appending(path: fileKey) }
        if lookup.indexed { return nil }
        let candidate = directoryURL.appending(path: fileKey)
        guard FileManager.default.fileExists(atPath: candidate.path) else { return nil }
        let size = (try? candidate.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        state.withLock { s in
            if s.entries[fileKey] == nil {
                s.entries[fileKey] = Entry(bytes: max(size, 0), lastAccess: now)
                s.totalBytes += max(size, 0)
            }
        }
        return candidate
    }
    func store(_ data: Data, forIdentity identity: String) {
        guard !data.isEmpty, data.count <= 24 * 1024 * 1024 else { return }
        let fileKey = Self.fileKey(for: identity)
        let byteCount = data.count
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.ensureDirectoryOnIOQueue()
            let fileURL = self.directoryURL.appending(path: fileKey)
            do {
                try data.write(to: fileURL, options: .atomic)
                let now = CACurrentMediaTime()
                let trimTarget: Int? = self.state.withLock { s in
                    if let previous = s.entries[fileKey] { s.totalBytes = max(0, s.totalBytes - previous.bytes) }
                    s.entries[fileKey] = Entry(bytes: byteCount, lastAccess: now)
                    s.totalBytes += byteCount
                    return s.totalBytes > s.capacityBytes + 32 * 1024 * 1024 ? s.capacityBytes : nil
                }
                if let trimTarget { self.trimIfNeededOnIOQueue(targetBytes: trimTarget) }
            } catch {}
        }
    }
    func trim(to targetBytes: Int) {
        let clamped = max(0, targetBytes)
        ioQueue.async { [weak self] in self?.trimIfNeededOnIOQueue(targetBytes: clamped) }
    }
    func clear() async {
        await withCheckedContinuation { continuation in
            ioQueue.async { [weak self] in
                if let self {
                    try? FileManager.default.removeItem(at: self.directoryURL)
                    self.hasPreparedDirectory.withLock { $0 = false }
                    self.state.withLock { s in
                        s.entries.removeAll()
                        s.totalBytes = 0
                        s.isIndexed = true
                    }
                    Self.fileKeyMemo.withLock { $0.removeAll(keepingCapacity: false) }
                }
                continuation.resume()
            }
        }
    }
    func waitForPendingWrites() async {
        await withCheckedContinuation { continuation in ioQueue.async { continuation.resume() } }
    }
    private static let fileKeyMemo = OSAllocatedUnfairLock<[String: String]>(initialState: [:])
    static func fileKey(for identity: String) -> String {
        if let cached = fileKeyMemo.withLock({ $0[identity] }) { return cached }
        let computed = BiliFastHexEncoder.sha256LowercaseHex(identity, prefixBytes: 16)
        fileKeyMemo.withLock { cache in
            if cache.count >= 2_048 { cache.removeAll(keepingCapacity: true) }
            cache[identity] = computed
        }
        return computed
    }
    private func ensureDirectoryOnIOQueue() {
        guard !hasPreparedDirectory.withLock({ $0 }) else { return }
        let fm = FileManager.default
        if !fm.fileExists(atPath: directoryURL.path) {
            try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }
        var url = directoryURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        hasPreparedDirectory.withLock { $0 = true }
    }
    private func buildInitialIndex() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directoryURL, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles])
        else {
            state.withLock { $0.isIndexed = true }
            return
        }
        var loaded: [String: Entry] = [:]
        loaded.reserveCapacity(urls.count)
        var total = 0
        for fileURL in urls {
            let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = max(values?.fileSize ?? 0, 0)
            let mtime = values?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0
            loaded[fileURL.lastPathComponent] = Entry(bytes: size, lastAccess: mtime)
            total += size
        }
        let trimTarget: Int? = state.withLock { s in
            for (k, v) in loaded where s.entries[k] == nil {
                s.entries[k] = v
                s.totalBytes += v.bytes
            }
            s.isIndexed = true
            return s.totalBytes > s.capacityBytes + 32 * 1024 * 1024 ? s.capacityBytes : nil
        }
        if let trimTarget { trimIfNeededOnIOQueue(targetBytes: trimTarget) }
    }
    private func trimIfNeededOnIOQueue(targetBytes: Int) {
        let evictionKeys: [(key: String, bytes: Int)] = state.withLock { s in
            guard s.totalBytes > targetBytes else { return [] }
            let sorted = s.entries.sorted { $0.value.lastAccess < $1.value.lastAccess }
            var remaining = s.totalBytes
            var victims: [(String, Int)] = []
            for (key, entry) in sorted {
                guard remaining > targetBytes else { break }
                victims.append((key, entry.bytes))
                remaining -= entry.bytes
            }
            for (key, bytes) in victims {
                s.entries.removeValue(forKey: key)
                s.totalBytes = max(0, s.totalBytes - bytes)
            }
            return victims
        }
        guard !evictionKeys.isEmpty else { return }
        let fm = FileManager.default
        for (key, _) in evictionKeys { try? fm.removeItem(at: directoryURL.appending(path: key)) }
    }
}

nonisolated struct RemoteImageSource: Hashable, Sendable {
    let url: URL
    let fallbackURL: URL?
    init(url: URL, fallbackURL: URL? = nil) {
        self.url = url
        self.fallbackURL = fallbackURL
    }
    var urls: [URL] { uniqueRemoteImageURLs([url, fallbackURL]) }
}

enum RemoteImageLoadingPhase: Equatable {
    case idle, loading, loaded, failed
}

@MainActor final class RemoteImageDisplayMemoryCache {
    static let shared = RemoteImageDisplayMemoryCache()
    private let cache = NSCache<NSString, UIImage>()
    private var appliedBudget: (countLimit: Int, costLimit: Int)?
    private var loadHits = 0, loadMisses = 0
    private var environmentObservers: [NSObjectProtocol] = []
    var currentBudgetLimits: (countLimit: Int, costLimit: Int) { (cache.countLimit, cache.totalCostLimit) }
    private init() {
        refreshAdaptiveBudget()
        let center = NotificationCenter.default
        environmentObservers = [
            center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.refreshAdaptiveBudget() }
            },
            center.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.refreshAdaptiveBudget() }
            },
        ]
    }
    func image(for identity: String) -> UIImage? { cache.object(forKey: identity as NSString) }
    func imageForLoad(for identity: String) -> UIImage? {
        if let image = cache.object(forKey: identity as NSString) {
            if RemoteImageDiagnosticsSettings.isRecordingEnabled { loadHits += 1 }
            return image
        }
        if RemoteImageDiagnosticsSettings.isRecordingEnabled { loadMisses += 1 }
        return nil
    }
    func recordSyncDisplayHitIfRecording() { if RemoteImageDiagnosticsSettings.isRecordingEnabled { loadHits += 1 } }
    func store(_ image: UIImage, for identity: String) {
        cache.setObject(image, forKey: identity as NSString, cost: image.memoryCost)
    }
    func clear() { cache.removeAllObjects() }
    func statistics() -> RemoteImageDisplayCacheStatistics {
        RemoteImageDisplayCacheStatistics(hits: loadHits, misses: loadMisses)
    }
    func resetDiagnostics() {
        loadHits = 0
        loadMisses = 0
    }
    func refreshAdaptiveBudget(isLowPowerModeEnabled: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled,
        thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState) {
        let constrained = isLowPowerModeEnabled || thermalState == .serious || thermalState == .critical
        let budget: (countLimit: Int, costLimit: Int) = constrained ? (80, 12 * 1024 * 1024) : (360, 64 * 1024 * 1024)
        guard appliedBudget?.countLimit != budget.countLimit || appliedBudget?.costLimit != budget.costLimit else {
            return
        }
        appliedBudget = budget
        cache.countLimit = budget.countLimit
        cache.totalCostLimit = budget.costLimit
        if constrained { cache.removeAllObjects() }
    }
}

struct CachedRemoteImage<Content: View, Placeholder: View>: View {
    let url, fallbackURL: URL?
    let scale: CGFloat
    let targetPixelSize: Int?
    let cachePolicy: RemoteImageCachePolicy
    let displayCachePolicy: RemoteImageDisplayCachePolicy
    let animatesAppearance: Bool
    private let resolvedURLs: [URL]
    private let cacheIdentity: String
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: (RemoteImageLoadingPhase, @escaping () -> Void) -> Placeholder
    init(url: URL?, fallbackURL: URL? = nil, scale: CGFloat = 1, targetPixelSize: Int? = nil,
        cachePolicy: RemoteImageCachePolicy = .standard, displayCachePolicy: RemoteImageDisplayCachePolicy = .retained,
        animatesAppearance: Bool = true, @ViewBuilder content: @escaping (Image) -> Content,
        @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.init(
            url: url, fallbackURL: fallbackURL, scale: scale, targetPixelSize: targetPixelSize,
            cachePolicy: cachePolicy, displayCachePolicy: displayCachePolicy, animatesAppearance: animatesAppearance,
            content: content, phasePlaceholder: { _, _ in placeholder() })
    }
    init(url: URL?, fallbackURL: URL? = nil, scale: CGFloat = 1, targetPixelSize: Int? = nil,
        cachePolicy: RemoteImageCachePolicy = .standard, displayCachePolicy: RemoteImageDisplayCachePolicy = .retained,
        animatesAppearance: Bool = true, @ViewBuilder content: @escaping (Image) -> Content,
        @ViewBuilder phasePlaceholder: @escaping (RemoteImageLoadingPhase, @escaping () -> Void) -> Placeholder) {
        self.url = url
        self.fallbackURL = fallbackURL
        self.scale = scale
        self.targetPixelSize = targetPixelSize
        self.cachePolicy = cachePolicy
        self.displayCachePolicy = displayCachePolicy
        self.animatesAppearance = animatesAppearance
        let urls = Self.resolveUniquePair(url: url, fallbackURL: fallbackURL)
        self.resolvedURLs = urls
        self.cacheIdentity = Self.makeCacheIdentity(
            urls: urls, targetPixelSize: targetPixelSize, scale: scale, cachePolicy: cachePolicy)
        self.content = content
        self.placeholder = phasePlaceholder
    }
    var body: some View {
        if let cached = Self.syncMemoryCachedImage(
            urls: resolvedURLs, identity: cacheIdentity, scale: scale, targetPixelSize: targetPixelSize,
            cachePolicy: cachePolicy, displayCachePolicy: displayCachePolicy)
        {
            content(Image(uiImage: cached)).onAppear {
                if RemoteImageDiagnosticsSettings.isRecordingEnabled {
                    RemoteImageDisplayMemoryCache.shared.recordSyncDisplayHitIfRecording()
                }
            }
        } else {
            CachedRemoteImageAsyncLoaderView(
                resolvedURLs: resolvedURLs, cacheIdentity: cacheIdentity, scale: scale,
                targetPixelSize: targetPixelSize, cachePolicy: cachePolicy, displayCachePolicy: displayCachePolicy,
                animatesAppearance: animatesAppearance, content: content, placeholder: placeholder)
        }
    }
    nonisolated static func resolveUniquePair(url: URL?, fallbackURL: URL?) -> [URL] {
        switch (url, fallbackURL) {
        case (.none, .none): return []
        case (.some(let primary), .none): return [primary]
        case (.none, .some(let fallback)): return [fallback]
        case (.some(let primary), .some(let fallback)):
            return primary == fallback ? [primary] : [primary, fallback]
        }
    }
    nonisolated static func makeCacheIdentity(urls: [URL], targetPixelSize: Int?, scale: CGFloat,
        cachePolicy: RemoteImageCachePolicy) -> String {
        let pixel = targetPixelSize ?? 0
        switch urls.count {
        case 0:
            return "|\(pixel)|\(scale)|\(cachePolicy)"
        case 1:
            return "\(urls[0].absoluteString)|\(pixel)|\(scale)|\(cachePolicy)"
        case 2:
            return "\(urls[0].absoluteString)|\(urls[1].absoluteString)|\(pixel)|\(scale)|\(cachePolicy)"
        default:
            return "\(urls.map(\.absoluteString).joined(separator: "|"))|\(pixel)|\(scale)|\(cachePolicy)"
        }
    }
    static func syncMemoryCachedImage(
        urls: [URL], identity: String, scale: CGFloat, targetPixelSize: Int?,
        cachePolicy: RemoteImageCachePolicy, displayCachePolicy: RemoteImageDisplayCachePolicy
    ) -> UIImage? {
        guard cachePolicy == .standard else { return nil }
        if displayCachePolicy.retainsImage,
            let image = RemoteImageDisplayMemoryCache.shared.image(for: identity)
        {
            return image
        }
        for candidateURL in urls {
            if let image = RemoteImageDecodedMemoryStore.shared.image(
                for: candidateURL, scale: scale, targetPixelSize: targetPixelSize)
            {
                return image
            }
        }
        return nil
    }
}

private struct CachedRemoteImageAsyncLoaderView<Content: View, Placeholder: View>: View {
    private struct LoadTaskKey: Equatable {
        let identity: String
        let reloadToken: Int
        let needsLoad: Bool
    }
    let resolvedURLs: [URL]
    let cacheIdentity: String
    let scale: CGFloat
    let targetPixelSize: Int?
    let cachePolicy: RemoteImageCachePolicy
    let displayCachePolicy: RemoteImageDisplayCachePolicy
    let animatesAppearance: Bool
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: (RemoteImageLoadingPhase, @escaping () -> Void) -> Placeholder
    @StateObject private var loader = CachedRemoteImageLoader()
    @State private var reloadToken = 0
    @State private var automaticRetryTask: Task<Void, Never>?
    var body: some View {
        let image = displayedImage
        let needsLoad = image == nil
        let taskKey = LoadTaskKey(identity: cacheIdentity, reloadToken: reloadToken, needsLoad: needsLoad)
        Group {
            if let image {
                content(Image(uiImage: image)).transition(animatesAppearance ? .opacity : .identity)
            } else { placeholder(loader.phase == .failed && reloadToken == 0 ? .loading : loader.phase, retry) }
        }.animation(animatesAppearance ? .easeInOut(duration: 0.10) : nil, value: image != nil).onChange(
            of: loader.phase
        ) { _, phase in scheduleAutomaticRetryIfNeeded(for: phase) }.task(id: taskKey) {
            guard needsLoad else {
                if loader.cachedImage(for: cacheIdentity) == nil {
                    RemoteImageDisplayMemoryCache.shared.recordSyncDisplayHitIfRecording()
                }
                return
            }
            await loader.loadResolved(
                urls: resolvedURLs, identity: cacheIdentity, scale: scale, targetPixelSize: targetPixelSize,
                cachePolicy: cachePolicy, displayCachePolicy: displayCachePolicy, clearsFailedMarkers: reloadToken > 0)
        }.onDisappear {
            automaticRetryTask?.cancel()
            automaticRetryTask = nil
            loader.cancel()
            if loader.image == nil && loader.phase != .idle { loader.reset() }
        }
    }
    private var displayedImage: UIImage? {
        if let image = loader.cachedImage(for: cacheIdentity) { return image }
        guard reloadToken == 0 else { return nil }
        return CachedRemoteImage<Content, Placeholder>.syncMemoryCachedImage(
            urls: resolvedURLs, identity: cacheIdentity, scale: scale, targetPixelSize: targetPixelSize,
            cachePolicy: cachePolicy, displayCachePolicy: displayCachePolicy)
    }
    private func retry() {
        automaticRetryTask?.cancel()
        automaticRetryTask = nil
        loader.reset()
        reloadToken &+= 1
    }
    private func scheduleAutomaticRetryIfNeeded(for phase: RemoteImageLoadingPhase) {
        guard phase == .failed, reloadToken == 0, automaticRetryTask == nil else {
            if phase != .failed {
                automaticRetryTask?.cancel()
                automaticRetryTask = nil
            }
            return
        }
        automaticRetryTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            loader.reset()
            reloadToken &+= 1
            automaticRetryTask = nil
        }
    }
}

nonisolated enum AvatarRemoteImageURLCache {
    private struct CacheKey: Hashable {
        let rawURL: String
        let pixelSize: Int
        let clarityPreset: RemoteImageClarityPreset
    }
    struct ResolvedPair: Equatable, Sendable {
        let thumbnailURL: URL?
        let sourceURL: URL?
    }
    private struct State {
        var entries: [CacheKey: ResolvedPair] = [:]
        var missCount = 0
    }
    private static let maximumEntries = 512
    private static let lock = OSAllocatedUnfairLock(initialState: State())
    static func resolve(
        urlString: String?, pixelSize: Int, clarityPreset: RemoteImageClarityPreset = RemoteImageClarityPreset.stored()
    ) -> ResolvedPair {
        guard let urlString, !urlString.isEmpty else { return ResolvedPair(thumbnailURL: nil, sourceURL: nil) }
        let key = CacheKey(rawURL: urlString, pixelSize: pixelSize, clarityPreset: clarityPreset)
        if let cached = lock.withLock({ $0.entries[key] }) { return cached }
        let normalized = urlString.normalizedBiliURL()
        let pair = ResolvedPair(
            thumbnailURL: URL(string: normalized.biliAvatarThumbnailURL(size: pixelSize)),
            sourceURL: URL(string: normalized))
        lock.withLock { state in
            if state.entries.count >= maximumEntries { state.entries.removeAll(keepingCapacity: true) }
            state.entries[key] = pair
            state.missCount += 1
        }
        return pair
    }
    static var missCountForTesting: Int { lock.withLock(\.missCount) }
    static func clear() {
        lock.withLock { state in
            state.entries.removeAll(keepingCapacity: true)
            state.missCount = 0
        }
    }
}

struct AvatarRemoteImage<Placeholder: View>: View {
    let urlString: String?
    let pixelSize: Int
    let displayCachePolicy: RemoteImageDisplayCachePolicy
    let animatesAppearance: Bool
    private let thumbnailURL, sourceURL: URL?
    @ViewBuilder let placeholder: () -> Placeholder
    init(urlString: String?, pixelSize: Int, displayCachePolicy: RemoteImageDisplayCachePolicy = .retained,
        animatesAppearance: Bool = false, @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.urlString = urlString
        self.pixelSize = pixelSize
        self.displayCachePolicy = displayCachePolicy
        self.animatesAppearance = animatesAppearance
        let resolved = AvatarRemoteImageURLCache.resolve(urlString: urlString, pixelSize: pixelSize)
        self.sourceURL = resolved.sourceURL
        self.thumbnailURL = resolved.thumbnailURL
        self.placeholder = placeholder
    }
    var body: some View {
        CachedRemoteImage(
            url: thumbnailURL, fallbackURL: sourceURL, targetPixelSize: pixelSize,
            displayCachePolicy: displayCachePolicy, animatesAppearance: animatesAppearance
        ) { $0.renderingMode(.original).resizable().scaledToFill() } placeholder: { placeholder() }
    }
}

@MainActor final class CachedRemoteImageLoader: ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var phase: RemoteImageLoadingPhase = .idle
    private var task: Task<Void, Never>?
    private var loadIdentity, imageIdentity: String?
    func cachedImage(for identity: String) -> UIImage? { imageIdentity == identity ? image : nil }
    func load(url: URL?, fallbackURL: URL? = nil, scale: CGFloat, targetPixelSize: Int?,
        cachePolicy: RemoteImageCachePolicy = .standard, displayCachePolicy: RemoteImageDisplayCachePolicy = .retained,
        priority: RemoteImageLoadPriority = .visible, clearsFailedMarkers: Bool = false) async {
        let urls = uniqueRemoteImageURLs([url, fallbackURL])
        let identity = CachedRemoteImage<EmptyView, EmptyView>.makeCacheIdentity(
            urls: urls, targetPixelSize: targetPixelSize, scale: scale, cachePolicy: cachePolicy)
        await loadResolved(
            urls: urls, identity: identity, scale: scale, targetPixelSize: targetPixelSize, cachePolicy: cachePolicy,
            displayCachePolicy: displayCachePolicy, priority: priority, clearsFailedMarkers: clearsFailedMarkers)
    }
    func loadResolved(urls: [URL], identity: String, scale: CGFloat, targetPixelSize: Int?,
        cachePolicy: RemoteImageCachePolicy = .standard, displayCachePolicy: RemoteImageDisplayCachePolicy = .retained,
        priority: RemoteImageLoadPriority = .visible, clearsFailedMarkers: Bool = false) async {
        guard !urls.isEmpty else {
            reset()
            return
        }
        if loadIdentity == identity, imageIdentity == identity, image != nil {
            if phase != .loaded { phase = .loaded }
            return
        }
        if loadIdentity == identity, let task {
            await task.value
            return
        }
        task?.cancel()
        loadIdentity = identity
        if imageIdentity != identity {
            if image != nil { image = nil }
            imageIdentity = nil
        }
        if cachePolicy == .standard, displayCachePolicy.retainsImage,
            let cachedImage = RemoteImageDisplayMemoryCache.shared.imageForLoad(for: identity) {
            assignLoaded(cachedImage, identity: identity, storeInDisplayCache: false)
            return
        }
        if cachePolicy == .standard {
            for candidateURL in urls {
                if let cachedImage = RemoteImageDecodedMemoryStore.shared.image(
                    for: candidateURL, scale: scale, targetPixelSize: targetPixelSize)
                {
                    assignLoaded(cachedImage, identity: identity, storeInDisplayCache: displayCachePolicy.retainsImage)
                    return
                }
            }
        }
        if phase != .loading { phase = .loading }
        if clearsFailedMarkers {
            for candidateURL in urls {
                await RemoteImageCache.shared.clearFailure(
                    for: candidateURL, scale: scale, targetPixelSize: targetPixelSize)
            }
        }
        task = Task(priority: .userInitiated) { [weak self, identity, urls, cachePolicy, displayCachePolicy] in
            for candidateURL in urls {
                guard !Task.isCancelled else { return }
                let loadedImage = await RemoteImageCache.shared.load(
                    url: candidateURL, scale: scale, targetPixelSize: targetPixelSize, cachePolicy: cachePolicy,
                    priority: priority)
                guard !Task.isCancelled else { return }
                guard let loadedImage else { continue }
                await MainActor.run {
                    guard let self, self.loadIdentity == identity else { return }
                    self.assignLoaded(
                        loadedImage, identity: identity, storeInDisplayCache: displayCachePolicy.retainsImage)
                }
                return
            }
            await MainActor.run {
                guard self?.loadIdentity == identity else { return }
                self?.phase = .failed
                self?.task = nil
            }
        }
        await task?.value
    }
    private func assignLoaded(_ loadedImage: UIImage, identity: String, storeInDisplayCache: Bool) {
        image = loadedImage
        imageIdentity = identity
        if storeInDisplayCache { RemoteImageDisplayMemoryCache.shared.store(loadedImage, for: identity) }
        phase = .loaded
        task = nil
    }
    func cancel() {
        task?.cancel()
        task = nil
    }
    func reset() {
        cancel()
        loadIdentity = nil
        imageIdentity = nil
        if image != nil { image = nil }
        if phase != .idle { phase = .idle }
    }
}

nonisolated private func uniqueRemoteImageURLs(_ urls: [URL?]) -> [URL] {
    urls.compactMap { $0 }.removingDuplicates()
}

actor RemoteImageCache {
    static let shared = RemoteImageCache()
    private let decodedMemoryStore: RemoteImageDecodedMemoryStore
    private let fastDiskCache: RemoteImageFastDiskCache?
    private enum ImageTaskResult {
        case image(UIImage, sourcePixelSize: CGSize?)
        case failed(formatUnsupported: Bool)
        case cancelled
    }
    private struct ImageLoadWaiter {
        let priority: RemoteImageLoadPriority
        let continuation: CheckedContinuation<ImageTaskResult, Never>
    }
    private struct InFlightImageLoad {
        let cachePolicy: RemoteImageCachePolicy
        let id: UUID
        let task: Task<Void, Never>
        let priorityHandle: BiliNetworkTaskPriorityHandle?
        var priority: RemoteImageLoadPriority
        var waiters: [UUID: ImageLoadWaiter]
    }
    private var inFlight: [ImageCacheKey: InFlightImageLoad] = [:]
    private var diskRequests: [ImageCacheKey: DiskRequestEntry] = [:]
    private var hits = 0, misses = 0, stores = 0, evictions = 0, inFlightReuseCount = 0, loadTaskCount = 0
    private var failedLoads: [ImageCacheKey: Date] = [:]
    private var avifUnsupportedBaseIdentities = Set<String>()
    private var appliedBudget: RemoteImageAdaptiveBudget?
    private var diskTrimTask, preconnectTask: Task<Void, Never>?
    private var session: URLSession
    private let makeSession: @Sendable () -> URLSession
    private let failedLoadTTL: TimeInterval = 2
    private let diskTrimDelayNanoseconds: UInt64 = 1_500_000_000
    private init() {
        let sessionFactory: @Sendable () -> URLSession = { BiliURLSessionFactory.makeImageSession() }
        makeSession = sessionFactory
        session = sessionFactory()
        decodedMemoryStore = RemoteImageDecodedMemoryStore.shared
        fastDiskCache = RemoteImageFastDiskCache.shared
        let initialBudget = RemoteImageAdaptiveBudget.current
        appliedBudget = initialBudget
        decodedMemoryStore.applyLimits(
            countLimit: initialBudget.memoryEntryLimit, costLimit: initialBudget.memoryCostLimit)
        fastDiskCache?.updateCapacity(initialBudget.diskCapacity)
        BiliURLSessionFactory.imageURLCache.memoryCapacity = initialBudget.urlCacheMemoryCapacity
        BiliURLSessionFactory.imageURLCache.diskCapacity = initialBudget.diskCapacity
    }
    #if DEBUG
        init(
            sessionFactory: @escaping @Sendable () -> URLSession,
            decodedMemoryStore: RemoteImageDecodedMemoryStore = RemoteImageDecodedMemoryStore(),
            fastDiskCache: RemoteImageFastDiskCache? = nil
        ) {
            makeSession = sessionFactory
            session = sessionFactory()
            self.decodedMemoryStore = decodedMemoryStore
            self.fastDiskCache = fastDiskCache
            let initialBudget = RemoteImageAdaptiveBudget.current
            appliedBudget = initialBudget
            decodedMemoryStore.applyLimits(
                countLimit: initialBudget.memoryEntryLimit, costLimit: initialBudget.memoryCostLimit)
            fastDiskCache?.updateCapacity(initialBudget.diskCapacity)
        }
    #endif
    func applyAdaptiveBudget() { applyAdaptiveBudgetIfNeeded() }
    func clearMemoryCache(cancelInFlight: Bool = false) {
        let evicted = decodedMemoryStore.clear()
        if RemoteImageDiagnosticsSettings.isRecordingEnabled { evictions += evicted }
        if cancelInFlight { cancelAllInFlightLoads() }
    }
    func preconnectImageHost(force: Bool = false) async {
        let activeSession = session
        preconnectTask?.cancel()
        let task = Task(priority: .utility) {
            guard !Task.isCancelled else { return }
            _ = await BiliNetworkPreconnectCoordinator.shared.preconnect(
                urls: [BiliURLSessionFactory.preconnectImageURL], using: activeSession, assumesHTTP3: true, force: force)
        }
        preconnectTask = task
        await task.value
    }
    func refreshNetworkSessionForPathChange() {
        applyAdaptiveBudgetIfNeeded()
        RemoteImageCDNHealthMemory.shared.reset()
        preconnectTask?.cancel()
        preconnectTask = nil
        let oldSession = session
        session = makeSession()
        oldSession.finishTasksAndInvalidate()
        cancelAllInFlightLoads()
    }
    private func cancelAllInFlightLoads() {
        let activeLoads = Array(inFlight.values)
        inFlight.removeAll()
        failedLoads.removeAll()
        for load in activeLoads {
            load.task.cancel()
            load.waiters.values.forEach { $0.continuation.resume(returning: .cancelled) }
        }
    }
    func image(for url: URL, scale: CGFloat = 1, targetPixelSize: Int? = nil,
        decodePolicy: RemoteImageDecodePolicy = .standard) -> UIImage? {
        if let image = cachedImage(
            for: url, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy) {
            if RemoteImageDiagnosticsSettings.isRecordingEnabled { hits += 1 }
            return image
        }
        if RemoteImageDiagnosticsSettings.isRecordingEnabled { misses += 1 }
        return nil
    }
    func sourcePixelSize(for url: URL) -> CGSize? {
        decodedMemoryStore.sourcePixelSize(forIdentity: url.absoluteString.biliImageCacheIdentityURLString())
    }
    func clearDiskCache() async {
        diskTrimTask?.cancel()
        diskTrimTask = nil
        BiliURLSessionFactory.imageURLCache.removeAllCachedResponses()
        diskRequests.removeAll()
        avifUnsupportedBaseIdentities.removeAll()
        await fastDiskCache?.clear()
    }
    func clearFailure(for url: URL, scale: CGFloat = 1, targetPixelSize: Int? = nil,
        decodePolicy: RemoteImageDecodePolicy = .standard) {
        let key = cacheKey(for: url, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy)
        failedLoads[key] = nil
        avifUnsupportedBaseIdentities.remove(url.absoluteString.biliImageOriginalURL())
    }
    func statistics() -> RemoteImageCacheStatistics {
        applyAdaptiveBudgetIfNeeded()
        trimDiskCacheIfNeeded(budget: appliedBudget ?? RemoteImageAdaptiveBudget.current)
        let fastDiskUsage = fastDiskCache?.currentDiskUsage ?? 0
        return RemoteImageCacheStatistics(memoryEntryCount: decodedMemoryStore.trackedEntryCount,
            inFlightCount: inFlight.count, memoryCostLimit: decodedMemoryStore.totalCostLimit,
            diskUsage: fastDiskUsage + BiliURLSessionFactory.imageURLCache.currentDiskUsage,
            diskCapacity: BiliURLSessionFactory.imageURLCache.diskCapacity, hits: hits, misses: misses, stores: stores,
            evictions: evictions, inFlightReuseCount: inFlightReuseCount, loadTaskCount: loadTaskCount)
    }
    func resetDiagnostics() {
        hits = 0
        misses = 0
        stores = 0
        evictions = 0
        inFlightReuseCount = 0
        loadTaskCount = 0
        RemoteImageCDNHealthMemory.shared.resetDiagnostics()
    }
    func prefetch(_ urls: [URL], scale: CGFloat = 1, targetPixelSize: Int? = 760, maximumConcurrentLoads: Int = 3,
        decodePolicy: RemoteImageDecodePolicy = .standard) async {
        await prefetch(
            urls.map { RemoteImageSource(url: $0) }, scale: scale, targetPixelSize: targetPixelSize,
            maximumConcurrentLoads: maximumConcurrentLoads, decodePolicy: decodePolicy)
    }
    func prefetch(_ sources: [RemoteImageSource], scale: CGFloat = 1, targetPixelSize: Int? = 760,
        maximumConcurrentLoads: Int = 3, decodePolicy: RemoteImageDecodePolicy = .standard) async {
        await RemoteImageLoadSuppressionGate.shared.waitUntilAllowed(priority: .prefetch)
        guard !Task.isCancelled else { return }
        applyAdaptiveBudgetIfNeeded()
        let imageBudget = RemoteImagePrefetchBudget.current
        var seen = Set<String>()
        let uniqueSources = sources.filter {
            let id = $0.urls.map(\.absoluteString).joined(separator: "|")
            return !id.isEmpty && seen.insert(id).inserted
        }
        let candidates = uniqueSources.prefix(imageBudget.maximumURLs).filter { source in
            source.urls.contains { url in
                let key = cacheKey(for: url, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy)
                return cachedImage(for: url, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy)
                    == nil && inFlight[key] == nil && !isTemporarilyFailed(key)
            }
        }
        guard !candidates.isEmpty else { return }
        let concurrentLoads = min(max(maximumConcurrentLoads, 1), imageBudget.maximumConcurrentLoads)
        await withTaskGroup(of: Void.self) { group in
            var iterator = candidates.makeIterator()
            for _ in 0..<concurrentLoads {
                guard let source = iterator.next() else { break }
                group.addTask {
                    await self.prefetchOne(
                        source, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy)
                }
            }
            while await group.next() != nil {
                guard !Task.isCancelled else {
                    group.cancelAll()
                    return
                }
                if let source = iterator.next() {
                    group.addTask {
                        await self.prefetchOne(
                            source, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy)
                    }
                }
            }
        }
    }
    func load(url: URL, scale: CGFloat, targetPixelSize: Int? = nil, cachePolicy: RemoteImageCachePolicy = .standard,
        priority: RemoteImageLoadPriority = .visible, decodePolicy: RemoteImageDecodePolicy = .standard
    ) async -> UIImage? {
        applyAdaptiveBudgetIfNeeded()
        if cachePolicy == .standard,
            let cached = cachedImage(
                for: url, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy) {
            if RemoteImageDiagnosticsSettings.isRecordingEnabled { hits += 1 }
            return cached
        }
        if priority != .visible || RemoteImageDiagnosticsSettings.isRecordingEnabled {
            await RemoteImageLoadSuppressionGate.shared.waitUntilAllowed(priority: priority)
        }
        guard !Task.isCancelled else { return nil }
        let webpFallbackURL = url.absoluteString.biliResizeWebPFallbackURLString().flatMap(URL.init(string:))
        let baseIdentity = webpFallbackURL != nil ? url.absoluteString.biliImageOriginalURL() : nil
        let primaryURL: URL
        let secondaryFallbackURL: URL?
        if let webpFallbackURL, let baseIdentity, avifUnsupportedBaseIdentities.contains(baseIdentity) {
            primaryURL = webpFallbackURL
            secondaryFallbackURL = nil
        } else {
            primaryURL = url
            secondaryFallbackURL = webpFallbackURL
        }
        let primaryOutcome = await loadCandidateChain(
            for: primaryURL, scale: scale, targetPixelSize: targetPixelSize, cachePolicy: cachePolicy,
            priority: priority, decodePolicy: decodePolicy, allowsImmediateFormatFallback: secondaryFallbackURL != nil)
        switch primaryOutcome {
        case .image(let image, _): return image
        case .cancelled: return nil
        case .failed(let formatUnsupported):
            if formatUnsupported, let baseIdentity { recordAVIFUnsupported(baseIdentity: baseIdentity) }
            guard let secondaryFallbackURL, !Task.isCancelled else { return nil }
            let fallbackKey = cacheKey(
                for: secondaryFallbackURL, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy)
            failedLoads[fallbackKey] = nil
            let fallbackOutcome = await loadCandidateChain(
                for: secondaryFallbackURL, scale: scale, targetPixelSize: targetPixelSize, cachePolicy: cachePolicy,
                priority: priority, decodePolicy: decodePolicy, allowsImmediateFormatFallback: false)
            if case .image(let image, _) = fallbackOutcome { return image }
            return nil
        }
    }
    private func loadCandidateChain(
        for url: URL, scale: CGFloat, targetPixelSize: Int?, cachePolicy: RemoteImageCachePolicy,
        priority: RemoteImageLoadPriority, decodePolicy: RemoteImageDecodePolicy, allowsImmediateFormatFallback: Bool
    ) async -> ImageTaskResult {
        let candidateURLs = imageCandidateURLs(for: url)
        var lastFormatUnsupported = false
        for candidateURL in candidateURLs {
            guard !Task.isCancelled else { return .cancelled }
            var result = await loadSingle(
                url: candidateURL, originalURL: url, scale: scale, targetPixelSize: targetPixelSize,
                cachePolicy: cachePolicy, priority: priority, decodePolicy: decodePolicy)
            assertIsolated()
            if case .cancelled = result {
                guard !Task.isCancelled else { return .cancelled }
                result = await loadSingle(
                    url: candidateURL, originalURL: url, scale: scale, targetPixelSize: targetPixelSize,
                    cachePolicy: cachePolicy, priority: priority, decodePolicy: decodePolicy)
                assertIsolated()
            }
            if Task.isCancelled { return .cancelled }
            switch result {
            case .image: return result
            case .failed(let formatUnsupported):
                lastFormatUnsupported = formatUnsupported
                if formatUnsupported && allowsImmediateFormatFallback { return .failed(formatUnsupported: true) }
                continue
            case .cancelled: return .cancelled
            }
        }
        return .failed(formatUnsupported: lastFormatUnsupported)
    }
    private func recordAVIFUnsupported(baseIdentity: String) {
        if avifUnsupportedBaseIdentities.count >= 512 { avifUnsupportedBaseIdentities.removeAll(keepingCapacity: true) }
        avifUnsupportedBaseIdentities.insert(baseIdentity)
    }
    private func loadSingle(url: URL, originalURL: URL, scale: CGFloat, targetPixelSize: Int?,
        cachePolicy: RemoteImageCachePolicy, priority: RemoteImageLoadPriority, decodePolicy: RemoteImageDecodePolicy
    ) async -> ImageTaskResult {
        let key = cacheKey(for: url, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy)
        if cachePolicy == .standard, let cached = cachedImage(
                for: url, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy) {
            if RemoteImageDiagnosticsSettings.isRecordingEnabled { hits += 1 }
            return .image(cached, sourcePixelSize: sourcePixelSize(for: url))
        }
        guard !isTemporarilyFailed(key) else {
            if RemoteImageDiagnosticsSettings.isRecordingEnabled { misses += 1 }
            return .failed(formatUnsupported: false)
        }
        guard !Task.isCancelled else { return .cancelled }
        let waiterID = UUID()
        let result = await withTaskCancellationHandler {
            await self.awaitSingleLoadWaiter(waiterID: waiterID, key: key, url: url, originalURL: originalURL,
                scale: scale, targetPixelSize: targetPixelSize, cachePolicy: cachePolicy, priority: priority,
                decodePolicy: decodePolicy)
        } onCancel: {
            Task { await self.cancelWaiter(waiterID, for: key) }
        }
        assertIsolated()
        return result
    }
    @inline(never) private func awaitSingleLoadWaiter(
        waiterID: UUID, key: ImageCacheKey, url: URL, originalURL: URL, scale: CGFloat, targetPixelSize: Int?,
        cachePolicy: RemoteImageCachePolicy, priority: RemoteImageLoadPriority, decodePolicy: RemoteImageDecodePolicy
    ) async -> ImageTaskResult {
        let result: ImageTaskResult = await withCheckedContinuation { continuation in
            assertIsolated()
            if Task.isCancelled {
                continuation.resume(returning: .cancelled)
                return
            }
            let waiter = ImageLoadWaiter(priority: priority, continuation: continuation)
            if let policy = inFlight[key]?.cachePolicy, cachePolicy == .standard || policy == cachePolicy {
                if RemoteImageDiagnosticsSettings.isRecordingEnabled { inFlightReuseCount += 1 }
                inFlight[key]?.waiters[waiterID] = waiter
                if priority == .visible, inFlight[key]?.priority == .prefetch {
                    inFlight[key]?.priority = .visible
                    inFlight[key]?.priorityHandle?.promote(to: priority.networkTaskPriority)
                    ResourceLoadingDiagnostics.shared.record(.visibleImagePromoted)
                }
                diskRequests[key]?.lastAccessedAt = Date()
                return
            }
            // A forced reload supersedes a cache-backed read. Its old completion is
            // ignored by finish(loadID:), so transfer every outstanding continuation.
            let previous = inFlight.removeValue(forKey: key)
            previous?.task.cancel()
            var waiters = previous?.waiters ?? [:]
            waiters[waiterID] = waiter
            let effectivePriority: RemoteImageLoadPriority = previous?.priority == .visible ? .visible : priority
            inFlight[key] = makeLoadTask(key: key, url: url, originalURL: originalURL, scale: scale,
                targetPixelSize: targetPixelSize, cachePolicy: cachePolicy, priority: effectivePriority,
                decodePolicy: decodePolicy, waiters: waiters)
        }
        assertIsolated()
        return result
    }
    private func cancelWaiter(_ waiterID: UUID, for key: ImageCacheKey) {
        guard var load = inFlight[key], let waiter = load.waiters.removeValue(forKey: waiterID) else { return }
        if load.waiters.isEmpty {
            inFlight[key] = nil
            diskRequests[key] = nil
            load.task.cancel()
        } else {
            let remainingPriority: RemoteImageLoadPriority =
                load.waiters.values.contains { $0.priority == .visible } ? .visible : .prefetch
            if load.priority != remainingPriority {
                load.priority = remainingPriority
                load.priorityHandle?.setPriority(remainingPriority.networkTaskPriority)
            }
            inFlight[key] = load
        }
        waiter.continuation.resume(returning: .cancelled)
    }
    private func finish(key: ImageCacheKey, loadID: UUID, result: ImageTaskResult) {
        guard let load = inFlight[key], load.id == loadID else { return }
        inFlight[key] = nil
        switch result {
        case .image(let image, let sourcePixelSize):
            failedLoads[key] = nil
            decodedMemoryStore.store(image, forCacheKey: key.stringKey, identity: key.identity,
                sourcePixelSize: sourcePixelSize)
            if RemoteImageDiagnosticsSettings.isRecordingEnabled { stores += 1 }
            scheduleDiskTrimIfNeeded()
            ResourceCacheAutoTrim.schedule()
        case .cancelled:
            diskRequests[key] = nil
            failedLoads[key] = nil
        case .failed(let formatUnsupported):
            diskRequests[key] = nil
            if !formatUnsupported { failedLoads[key] = Date() }
        }
        for waiter in load.waiters.values { waiter.continuation.resume(returning: result) }
    }
    private func prefetchOne(_ source: RemoteImageSource, scale: CGFloat, targetPixelSize: Int?,
        decodePolicy: RemoteImageDecodePolicy) async {
        guard !Task.isCancelled else { return }
        for url in source.urls {
            if await load(url: url, scale: scale, targetPixelSize: targetPixelSize, cachePolicy: .standard,
                priority: .prefetch, decodePolicy: decodePolicy) != nil
            { return }
        }
    }
    private func makeLoadTask(key: ImageCacheKey, url: URL, originalURL: URL, scale: CGFloat, targetPixelSize: Int?,
        cachePolicy: RemoteImageCachePolicy, priority: RemoteImageLoadPriority, decodePolicy: RemoteImageDecodePolicy,
        waiters: [UUID: ImageLoadWaiter]) -> InFlightImageLoad {
        let session = session
        let fastDiskCache = fastDiskCache
        let effectiveTargetPixelSize = effectiveTargetPixelSize(
            targetPixelSize, scale: scale, decodePolicy: decodePolicy)
        let isAVIFThumbnail = url.absoluteString.biliResizeWebPFallbackURLString() != nil
        var request = URLRequest(url: url)
        request.cachePolicy = cachePolicy.requestCachePolicy
        for (headerKey, headerValue) in BiliURLSessionFactory.imageHeaders() {
            request.setValue(headerValue, forHTTPHeaderField: headerKey)
        }
        let retryPolicy: BiliNetworkRetryPolicy =
            RemoteImageCDNFailoverPolicy.isEligible(url) ? .imageFailover : .image
        if cachePolicy == .standard { recordDiskRequest(key: key, request: request) }
        if RemoteImageDiagnosticsSettings.isRecordingEnabled { loadTaskCount += 1 }
        let loadID = UUID()
        let networkPriority = priority.networkTaskPriority
        let priorityHandle = BiliNetworkTaskPriorityHandle(priority: networkPriority)
        let identity = key.identity
        let task = Task.detached(priority: priority.taskPriority) { [weak self] in
            let result: ImageTaskResult = await {
                guard !Task.isCancelled else {
                    RemoteImageCDNHealthMemory.shared.recordCancellation(for: url)
                    return .cancelled
                }
                if cachePolicy == .standard, let diskFileURL = fastDiskCache?.existingFileURL(forIdentity: identity) {
                    if let decoded = await RemoteImageDecodePool.readAndDecodeFromDisk(
                        fileURL: diskFileURL, scale: scale, targetPixelSize: effectiveTargetPixelSize,
                        priority: priority)
                    {
                        return .image(decoded.image, sourcePixelSize: decoded.sourcePixelSize)
                    }
                    guard !Task.isCancelled else { return .cancelled }
                }
                RemoteImageCDNHealthMemory.shared.recordRequest(for: url, originalURL: originalURL)
                do {
                    let (data, response) = try await BiliNetworkRetry.data(
                        session: session, request: request, priority: networkPriority, priorityHandle: priorityHandle,
                        policy: retryPolicy)
                    guard !Task.isCancelled else {
                        RemoteImageCDNHealthMemory.shared.recordCancellation(for: url)
                        return .cancelled
                    }
                    guard let response = response as? HTTPURLResponse else {
                        RemoteImageCDNHealthMemory.shared.recordOtherFailure(for: url)
                        return .failed(formatUnsupported: false)
                    }
                    guard (200..<300).contains(response.statusCode) else {
                        if isAVIFThumbnail && [400, 404, 415, 422].contains(response.statusCode) {
                            return .failed(formatUnsupported: true)
                        }
                        if RemoteImageCDNFailoverPolicy.shouldDemote(statusCode: response.statusCode) {
                            RemoteImageCDNHealthMemory.shared.recordTransientFailure(for: url)
                        } else { RemoteImageCDNHealthMemory.shared.recordHTTPFailure(for: url) }
                        return .failed(formatUnsupported: false)
                    }
                    RemoteImageCDNHealthMemory.shared.recordSuccess(for: url)
                    guard let decoded = await RemoteImageDecodePool.decode(
                        data: data, scale: scale, targetPixelSize: effectiveTargetPixelSize, priority: priority)
                    else {
                        guard !Task.isCancelled else {
                            RemoteImageCDNHealthMemory.shared.recordCancellation(for: url)
                            return .cancelled
                        }
                        if isAVIFThumbnail { return .failed(formatUnsupported: true) }
                        RemoteImageCDNHealthMemory.shared.recordDecodeFailure(for: url)
                        return .failed(formatUnsupported: false)
                    }
                    guard !Task.isCancelled else { return .cancelled }
                    if cachePolicy == .standard { fastDiskCache?.store(data, forIdentity: identity) }
                    return .image(decoded.image, sourcePixelSize: decoded.sourcePixelSize)
                } catch {
                    if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                        RemoteImageCDNHealthMemory.shared.recordCancellation(for: url)
                        return .cancelled
                    } else if RemoteImageCDNFailoverPolicy.shouldDemote(error: error) {
                        RemoteImageCDNHealthMemory.shared.recordTransientFailure(for: url)
                    } else { RemoteImageCDNHealthMemory.shared.recordOtherFailure(for: url) }
                    return .failed(formatUnsupported: false)
                }
            }()
            await self?.finish(key: key, loadID: loadID, result: result)
        }
        return InFlightImageLoad(cachePolicy: cachePolicy, id: loadID, task: task, priorityHandle: priorityHandle,
            priority: priority, waiters: waiters)
    }
    private func cacheKey(for url: URL, scale: CGFloat, targetPixelSize: Int?,
        decodePolicy: RemoteImageDecodePolicy = .standard) -> ImageCacheKey {
        ImageCacheKey(identity: url.absoluteString.biliImageCacheIdentityURLString(),
            targetPixelSize: effectiveTargetPixelSize(targetPixelSize, scale: scale, decodePolicy: decodePolicy))
    }
    private func cachedImage(for url: URL, scale: CGFloat, targetPixelSize: Int?,
        decodePolicy: RemoteImageDecodePolicy = .standard) -> UIImage? {
        decodedMemoryStore.image(
            for: url, scale: scale, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy
        )
    }
    private func imageCandidateURLs(for url: URL) -> [URL] {
        RemoteImageCDNHealthMemory.shared.orderedCandidates(for: [url])
    }
    private func isTemporarilyFailed(_ key: ImageCacheKey) -> Bool {
        guard let failedAt = failedLoads[key] else { return false }
        if Date().timeIntervalSince(failedAt) < failedLoadTTL { return true }
        failedLoads[key] = nil
        return false
    }
    private func applyAdaptiveBudgetIfNeeded() {
        RemoteImageDecodePool.applyAdaptiveEnvironment(PlaybackEnvironment.current)
        let budget = RemoteImageAdaptiveBudget.current
        guard appliedBudget != budget else { return }
        appliedBudget = budget
        decodedMemoryStore.applyLimits(countLimit: budget.memoryEntryLimit, costLimit: budget.memoryCostLimit)
        fastDiskCache?.updateCapacity(budget.diskCapacity)
        BiliURLSessionFactory.imageURLCache.memoryCapacity = budget.urlCacheMemoryCapacity
        BiliURLSessionFactory.imageURLCache.diskCapacity = budget.diskCapacity
        if budget.trimsMemoryImmediately { clearMemoryCache(cancelInFlight: false) }
        trimDiskCacheIfNeeded(budget: budget)
    }
    private func scheduleDiskTrimIfNeeded() {
        guard diskTrimTask == nil else { return }
        diskTrimTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.diskTrimDelayNanoseconds)
            guard !Task.isCancelled else { return }
            await self.performScheduledDiskTrim()
        }
    }
    private func performScheduledDiskTrim() {
        diskTrimTask = nil
        applyAdaptiveBudgetIfNeeded()
        trimDiskCacheIfNeeded(budget: appliedBudget ?? RemoteImageAdaptiveBudget.current)
    }
    private func trimDiskCacheIfNeeded(budget: RemoteImageAdaptiveBudget) {
        if budget.trimsDiskWhenOverBudget, let fastDiskCache,
            fastDiskCache.currentDiskUsage > budget.diskCapacity + budget.diskTrimSlackBytes
        {
            fastDiskCache.trim(to: max(0, budget.diskCapacity - budget.diskTrimSlackBytes / 2))
        }
        guard budget.trimsDiskWhenOverBudget,
            BiliURLSessionFactory.imageURLCache.currentDiskUsage > budget.diskCapacity + budget.diskTrimSlackBytes
        else { return }
        let targetUsage = max(0, budget.diskCapacity - budget.diskTrimSlackBytes / 2)
        for key in diskRequests.sorted(by: { $0.value.lastAccessedAt < $1.value.lastAccessedAt }).map(\.key) {
            guard BiliURLSessionFactory.imageURLCache.currentDiskUsage > targetUsage else { return }
            guard let entry = diskRequests.removeValue(forKey: key) else { continue }
            BiliURLSessionFactory.imageURLCache.removeCachedResponse(for: entry.request)
            if RemoteImageDiagnosticsSettings.isRecordingEnabled { evictions += 1 }
        }
        guard BiliURLSessionFactory.imageURLCache.currentDiskUsage > budget.diskCapacity + budget.diskTrimSlackBytes
        else { return }
        BiliURLSessionFactory.imageURLCache.removeAllCachedResponses()
        if RemoteImageDiagnosticsSettings.isRecordingEnabled { evictions += diskRequests.count }
        diskRequests.removeAll()
    }
    private func recordDiskRequest(key: ImageCacheKey, request: URLRequest) {
        diskRequests[key] = DiskRequestEntry(request: request, lastAccessedAt: Date())
        if diskRequests.count > 2_400 {
            for oldKey in diskRequests.sorted(by: { $0.value.lastAccessedAt < $1.value.lastAccessedAt })
                .prefix(diskRequests.count - 1_800).map(\.key) { diskRequests.removeValue(forKey: oldKey) }
        }
    }
    private func effectiveTargetPixelSize(_ targetPixelSize: Int?, scale: CGFloat,
        decodePolicy: RemoteImageDecodePolicy = .standard) -> Int {
        RemoteImageDecodeSizing.effectiveTargetPixelSize(
            targetPixelSize, scale: scale, policy: decodePolicy, environment: PlaybackEnvironment.current)
    }
}

nonisolated private struct RemoteImagePrefetchBudget: Sendable {
    let maximumURLs, maximumConcurrentLoads: Int
    nonisolated static var current: RemoteImagePrefetchBudget {
        let env = PlaybackEnvironment.current
        if env.isLowPowerModeEnabled || env.isThermallyConstrained {
            return RemoteImagePrefetchBudget(maximumURLs: 4, maximumConcurrentLoads: 1)
        }
        return (env.networkClass == .wifi || env.networkClass == .unknown)
            ? RemoteImagePrefetchBudget(maximumURLs: 16, maximumConcurrentLoads: 6)
            : RemoteImagePrefetchBudget(maximumURLs: 8, maximumConcurrentLoads: 3)
    }
}

nonisolated private struct RemoteImageAdaptiveBudget: Equatable, Sendable {
    let memoryEntryLimit, memoryCostLimit, urlCacheMemoryCapacity, diskCapacity, diskTrimSlackBytes: Int
    let trimsMemoryImmediately, trimsDiskWhenOverBudget: Bool
    nonisolated static var current: RemoteImageAdaptiveBudget {
        let env = PlaybackEnvironment.current
        if env.isLowPowerModeEnabled || env.isThermallyConstrained {
            return RemoteImageAdaptiveBudget(memoryEntryLimit: 160, memoryCostLimit: 28 * 1024 * 1024,
                urlCacheMemoryCapacity: 12 * 1024 * 1024, diskCapacity: 192 * 1024 * 1024,
                diskTrimSlackBytes: 24 * 1024 * 1024, trimsMemoryImmediately: true, trimsDiskWhenOverBudget: true)
        }
        return (env.networkClass == .wifi || env.networkClass == .unknown)
            ? RemoteImageAdaptiveBudget(memoryEntryLimit: 420, memoryCostLimit: 72 * 1024 * 1024,
                urlCacheMemoryCapacity: 32 * 1024 * 1024, diskCapacity: 512 * 1024 * 1024,
                diskTrimSlackBytes: 64 * 1024 * 1024, trimsMemoryImmediately: false, trimsDiskWhenOverBudget: true)
            : RemoteImageAdaptiveBudget(memoryEntryLimit: 240, memoryCostLimit: 40 * 1024 * 1024,
                urlCacheMemoryCapacity: 18 * 1024 * 1024, diskCapacity: 256 * 1024 * 1024,
                diskTrimSlackBytes: 32 * 1024 * 1024, trimsMemoryImmediately: false, trimsDiskWhenOverBudget: true)
    }
}

nonisolated private struct ImageCacheKey: Hashable, Sendable {
    let identity: String
    let targetPixelSize: Int?
    nonisolated var stringKey: String { "\(identity)#px=\(targetPixelSize ?? 0)" }
    nonisolated var nsKey: NSURL {
        let cacheString = stringKey
        return NSURL(string: cacheString) ?? NSURL(fileURLWithPath: cacheString)
    }
}

private struct DiskRequestEntry {
    let request: URLRequest
    var lastAccessedAt: Date
}

extension UIImage {
    private nonisolated static func pixelSize(of source: CGImageSource) -> CGSize? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = props[kCGImagePropertyPixelWidth] as? NSNumber,
            let height = props[kCGImagePropertyPixelHeight] as? NSNumber,
            width.doubleValue > 0, height.doubleValue > 0
        else { return nil }
        return CGSize(width: width.doubleValue, height: height.doubleValue)
    }
    nonisolated static func sourcePixelSize(data: Data) -> CGSize? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(pixelSize(of:))
    }
    nonisolated static func downsampledImageWithSourcePixelSize(data: Data, scale: CGFloat, targetPixelSize: Int?) -> (
        image: UIImage, sourcePixelSize: CGSize?, didDecodeImmediately: Bool)? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false, kCGImageSourceShouldCacheImmediately: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
            return UIImage(data: data, scale: scale).map { ($0, nil, false) }
        }
        let sourceSize = pixelSize(of: source)
        let thumbnailOptions: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(96, targetPixelSize ?? Int(1200 * max(scale, 1)))]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) {
            return (UIImage(cgImage: cgImage, scale: scale, orientation: .up), sourceSize, true)
        }
        return UIImage(data: data, scale: scale).map { ($0, sourceSize, false) }
    }
    nonisolated static func downsampledImage(data: Data, scale: CGFloat, targetPixelSize: Int?) -> UIImage? {
        downsampledImageWithSourcePixelSize(data: data, scale: scale, targetPixelSize: targetPixelSize)?.image
    }
    nonisolated var memoryCost: Int { cgImage.map { max($0.bytesPerRow * $0.height, 1) } ?? 1 }
    nonisolated var hasAlphaChannel: Bool {
        guard let cgImage else { return false }
        switch cgImage.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly: return true
        case .none, .noneSkipFirst, .noneSkipLast: return false
        @unknown default: return false
        }
    }
}

nonisolated enum RemoteImageDiagnosticsSettings {
    static let storageKey = "cc.bili.display.remoteImageDiagnosticsEnabled.v1"
    static let defaultIsEnabled = false
    static func isEnabled(in userDefaults: UserDefaults = .standard) -> Bool {
        userDefaults.object(forKey: storageKey) as? Bool ?? defaultIsEnabled
    }
    static var isRecordingEnabled: Bool { RemoteImageDiagnosticsRuntime.shared.isEnabled }
    static func setEnabled(_ isEnabled: Bool, in userDefaults: UserDefaults = .standard) {
        userDefaults.set(isEnabled, forKey: storageKey)
        if userDefaults === UserDefaults.standard { RemoteImageDiagnosticsRuntime.shared.setEnabled(isEnabled) }
    }
}

nonisolated final class RemoteImageDiagnosticsRuntime: Sendable {
    static let shared = RemoteImageDiagnosticsRuntime()
    private let enabled = OSAllocatedUnfairLock(initialState: RemoteImageDiagnosticsSettings.isEnabled())
    var isEnabled: Bool { enabled.withLock { $0 } }
    func setEnabled(_ isEnabled: Bool) { enabled.withLock { $0 = isEnabled } }
}

nonisolated enum RemoteImageCDNFailoverPolicy {
    static let failureTTL: TimeInterval = 30
    static let failureThreshold = 2
    static let interchangeableHosts = ["i0.hdslb.com", "i1.hdslb.com", "i2.hdslb.com"]
    static func isEligible(_ url: URL) -> Bool {
        guard let host = url.host else { return false }
        if host == "i0.hdslb.com" || host == "i1.hdslb.com" || host == "i2.hdslb.com" { return true }
        return interchangeableHosts.contains(host.lowercased())
    }
    static func candidateURLs(for url: URL) -> [URL] {
        let raw = url.absoluteString
        if url.port == nil, url.user == nil, url.password == nil,
            raw.hasPrefix("https://i"), raw.utf8.count >= 20
        {
            let restStart = raw.index(raw.startIndex, offsetBy: 20)
            let hostSlice = raw[raw.index(raw.startIndex, offsetBy: 8)..<restStart]
            if (hostSlice == "i0.hdslb.com" || hostSlice == "i1.hdslb.com" || hostSlice == "i2.hdslb.com"),
                restStart == raw.endIndex || raw[restStart] == "/" || raw[restStart] == "?" || raw[restStart] == "#"
            {
                let rest = raw[restStart...]
                var result: [URL] = []
                result.reserveCapacity(3)
                for host in interchangeableHosts {
                    if host == hostSlice {
                        result.append(url)
                    } else if let candidate = URL(string: "https://\(host)\(rest)") {
                        result.append(candidate)
                    }
                }
                return result
            }
        }
        guard let sourceHost = url.host?.lowercased(), interchangeableHosts.contains(sourceHost) else { return [url] }
        return interchangeableHosts.compactMap { host in
            guard host != sourceHost else { return url }
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.host = host
            return components?.url
        }
    }
    static func shouldDemote(statusCode: Int) -> Bool {
        BiliNetworkRetryPolicy.image.shouldRetry(statusCode: statusCode)
    }
    static func shouldDemote(error: Error) -> Bool {
        guard !(error is CancellationError), let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .networkConnectionLost,
            .cannotLoadFromNetwork, .badServerResponse, .resourceUnavailable:
            return true
        default: return false
        }
    }
}

nonisolated struct RemoteImageCDNHostDiagnostics: Sendable, Equatable, Identifiable {
    let host: String
    let requestCount, successCount, transientFailureCount, httpFailureCount, decodeFailureCount, otherFailureCount: Int
    let cancellationCount: Int
    var id: String { host }
}

nonisolated struct RemoteImageCDNDegradedHost: Sendable, Equatable, Identifiable {
    let host: String
    let remainingTime: TimeInterval
    var id: String { host }
}

nonisolated struct RemoteImageCDNDiagnosticsSnapshot: Sendable, Equatable {
    let requestCount, successCount, transientFailureCount, httpFailureCount, decodeFailureCount, otherFailureCount: Int
    let cancellationCount, automaticSwitchCount: Int
    let hosts: [RemoteImageCDNHostDiagnostics]
    let degradedHosts: [RemoteImageCDNDegradedHost]
}

nonisolated final class RemoteImageCDNHealthMemory: Sendable {
    static let shared = RemoteImageCDNHealthMemory()
    private struct HostCounters: Sendable {
        var requestCount = 0, successCount = 0, transientFailureCount = 0, httpFailureCount = 0
        var decodeFailureCount = 0, otherFailureCount = 0, cancellationCount = 0
    }
    private struct State: Sendable {
        var unhealthyUntilByHost: [String: Date] = [:]
        var consecutiveFailuresByHost: [String: (count: Int, lastAt: Date)] = [:]
        var totals = HostCounters()
        var automaticSwitchCount = 0
        var countersByHost: [String: HostCounters] = [:]
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let failureTTL: TimeInterval
    private let failureThreshold: Int
    init(failureTTL: TimeInterval = RemoteImageCDNFailoverPolicy.failureTTL,
        failureThreshold: Int = RemoteImageCDNFailoverPolicy.failureThreshold) {
        self.failureTTL = max(failureTTL, 1)
        self.failureThreshold = max(failureThreshold, 1)
    }
    func orderedCandidates(for urls: [URL], now: Date = Date()) -> [URL] {
        let candidates = urls.removingDuplicates().flatMap(RemoteImageCDNFailoverPolicy.candidateURLs)
            .removingDuplicates()
        let unhealthyHosts = state.withLock { s -> Set<String> in
            s.unhealthyUntilByHost = s.unhealthyUntilByHost.filter { $0.value > now }
            return Set(s.unhealthyUntilByHost.keys)
        }
        guard !unhealthyHosts.isEmpty else { return candidates }
        let isUnhealthy: (URL) -> Bool = { $0.host.map { unhealthyHosts.contains($0.lowercased()) } ?? false }
        return candidates.filter { !isUnhealthy($0) } + candidates.filter(isUnhealthy)
    }
    func recordRequest(for url: URL, originalURL: URL) {
        guard RemoteImageCDNFailoverPolicy.isEligible(url), let host = url.host?.lowercased(),
            RemoteImageDiagnosticsSettings.isRecordingEnabled
        else { return }
        let originalHost = originalURL.host?.lowercased()
        let isOriginalEligible = RemoteImageCDNFailoverPolicy.isEligible(originalURL)
        state.withLock { s in
            s.totals.requestCount += 1
            s.countersByHost[host, default: HostCounters()].requestCount += 1
            if isOriginalEligible, originalHost != host { s.automaticSwitchCount += 1 }
        }
    }
    func recordTransientFailure(for url: URL, now: Date = Date()) {
        guard RemoteImageCDNFailoverPolicy.isEligible(url), let host = url.host?.lowercased() else { return }
        let isRecording = RemoteImageDiagnosticsSettings.isRecordingEnabled
        state.withLock { s in
            if isRecording {
                s.totals.transientFailureCount += 1
                s.countersByHost[host, default: HostCounters()].transientFailureCount += 1
            }
            let previous = s.consecutiveFailuresByHost[host]
            let nextCount =
                (previous.map { now.timeIntervalSince($0.lastAt) <= failureTTL } ?? false) ? (previous?.count
                    ?? 0) + 1 : 1
            if nextCount >= failureThreshold {
                s.unhealthyUntilByHost[host] = now.addingTimeInterval(failureTTL)
                s.consecutiveFailuresByHost[host] = nil
            } else { s.consecutiveFailuresByHost[host] = (count: nextCount, lastAt: now) }
        }
    }
    func recordHTTPFailure(for url: URL) { recordCounter(for: url) { $0.httpFailureCount += 1 } }
    func recordDecodeFailure(for url: URL) { recordCounter(for: url) { $0.decodeFailureCount += 1 } }
    func recordOtherFailure(for url: URL) { recordCounter(for: url) { $0.otherFailureCount += 1 } }
    func recordCancellation(for url: URL) { recordCounter(for: url) { $0.cancellationCount += 1 } }
    func recordSuccess(for url: URL) {
        guard RemoteImageCDNFailoverPolicy.isEligible(url), let host = url.host?.lowercased() else { return }
        let isRecording = RemoteImageDiagnosticsSettings.isRecordingEnabled
        state.withLock { s in
            if isRecording {
                s.totals.successCount += 1
                s.countersByHost[host, default: HostCounters()].successCount += 1
            }
            s.unhealthyUntilByHost[host] = nil
            s.consecutiveFailuresByHost[host] = nil
        }
    }
    func diagnostics(now: Date = Date()) -> RemoteImageCDNDiagnosticsSnapshot {
        state.withLock { s in
            s.unhealthyUntilByHost = s.unhealthyUntilByHost.filter { $0.value > now }
            let hosts = RemoteImageCDNFailoverPolicy.interchangeableHosts.map { host in
                let c = s.countersByHost[host, default: HostCounters()]
                return RemoteImageCDNHostDiagnostics(host: host, requestCount: c.requestCount,
                    successCount: c.successCount, transientFailureCount: c.transientFailureCount,
                    httpFailureCount: c.httpFailureCount, decodeFailureCount: c.decodeFailureCount,
                    otherFailureCount: c.otherFailureCount, cancellationCount: c.cancellationCount)
            }
            let degradedHosts = RemoteImageCDNFailoverPolicy.interchangeableHosts.compactMap { host in
                s.unhealthyUntilByHost[host].map {
                    RemoteImageCDNDegradedHost(host: host, remainingTime: max(0, $0.timeIntervalSince(now)))
                }
            }
            return RemoteImageCDNDiagnosticsSnapshot(requestCount: s.totals.requestCount,
                successCount: s.totals.successCount, transientFailureCount: s.totals.transientFailureCount,
                httpFailureCount: s.totals.httpFailureCount, decodeFailureCount: s.totals.decodeFailureCount,
                otherFailureCount: s.totals.otherFailureCount, cancellationCount: s.totals.cancellationCount,
                automaticSwitchCount: s.automaticSwitchCount, hosts: hosts, degradedHosts: degradedHosts)
        }
    }
    func resetDiagnostics() {
        state.withLock { s in
            s.totals = HostCounters()
            s.automaticSwitchCount = 0
            s.countersByHost.removeAll()
        }
    }
    func reset() {
        state.withLock { s in
            s.unhealthyUntilByHost.removeAll()
            s.consecutiveFailuresByHost.removeAll()
        }
    }
    private func recordCounter(for url: URL, _ update: @Sendable (inout HostCounters) -> Void) {
        guard RemoteImageCDNFailoverPolicy.isEligible(url), let host = url.host?.lowercased(),
            RemoteImageDiagnosticsSettings.isRecordingEnabled
        else { return }
        state.withLock { s in
            update(&s.totals)
            var hostCounters = s.countersByHost[host, default: HostCounters()]
            update(&hostCounters)
            s.countersByHost[host] = hostCounters
        }
    }
}

nonisolated enum RemoteImageDecodePolicy: Hashable, Sendable {
    case standard, highQualityViewer
}

nonisolated enum RemoteImageDecodeSizing {
    static let highQualityViewerMaximumPixelSize = 16_000
    static func effectiveTargetPixelSize(_ targetPixelSize: Int?, scale: CGFloat, policy: RemoteImageDecodePolicy,
        environment: PlaybackEnvironment) -> Int {
        let requested = targetPixelSize ?? Int((1_200 * max(scale, 1)).rounded(.up))
        if policy == .highQualityViewer { return max(96, min(requested, highQualityViewerMaximumPixelSize)) }
        let constrained = environment.isLowPowerModeEnabled || environment.isThermallyConstrained
        let wifiOrUnknown = environment.networkClass == .wifi || environment.networkClass == .unknown
        let maximumPixelSize = targetPixelSize == nil ? (constrained ? 640 : (wifiOrUnknown ? 1_280 : 760))
            : (constrained ? 960 : (wifiOrUnknown ? 2_600 : 1_024))
        return max(96, min(requested, maximumPixelSize))
    }
}

enum FastScrollImageLoadSuppression { static let resumeDelayNanoseconds: UInt64 = 40_000_000 }

enum FastScrollImageLoadSuppressionPolicy {
    nonisolated static func suppressesNetworkLoads(phase: ScrollPhase) -> Bool {
        phase == .interacting || phase == .decelerating
    }
    nonisolated static func shouldWaitForNetwork(hasCachedImage: Bool, suppressionActive: Bool) -> Bool {
        !hasCachedImage && suppressionActive
    }
}

nonisolated struct RemoteImageScrollLoadSuppressionStatistics: Sendable, Equatable {
    let visibleBypassCount, deferredPrefetchCount, activeScopeCount: Int
    static let empty = RemoteImageScrollLoadSuppressionStatistics(
        visibleBypassCount: 0, deferredPrefetchCount: 0, activeScopeCount: 0)
}

actor RemoteImageLoadSuppressionGate {
    static let shared = RemoteImageLoadSuppressionGate()
    private var activeScopes = Set<UUID>()
    private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var visibleBypassCount = 0
    private var deferredPrefetchCount = 0
    func setSuppressed(_ isSuppressed: Bool, for scopeID: UUID) {
        if isSuppressed {
            activeScopes.insert(scopeID)
        } else {
            activeScopes.remove(scopeID)
            resumeWaitersIfAllowed()
        }
    }
    func waitUntilAllowed(priority: RemoteImageLoadPriority = .prefetch, hasCachedImage: Bool = false) async {
        guard !hasCachedImage else { return }
        if priority == .visible {
            if RemoteImageDiagnosticsSettings.isRecordingEnabled, !activeScopes.isEmpty { visibleBypassCount += 1 }
            return
        }
        guard FastScrollImageLoadSuppressionPolicy.shouldWaitForNetwork(
            hasCachedImage: hasCachedImage, suppressionActive: !activeScopes.isEmpty)
        else { return }
        if RemoteImageDiagnosticsSettings.isRecordingEnabled { deferredPrefetchCount += 1 }
        let waiterID = UUID()
        await withTaskCancellationHandler {
            await self.awaitUnsuppressedWaiter(id: waiterID)
        } onCancel: {
            Task { await self.cancelWaiter(waiterID) }
        }
        assertIsolated()
    }
    @inline(never) private func awaitUnsuppressedWaiter(id waiterID: UUID) async {
        await withCheckedContinuation { continuation in
            assertIsolated()
            guard !activeScopes.isEmpty, !Task.isCancelled else {
                continuation.resume()
                return
            }
            waiters[waiterID] = continuation
        }
        assertIsolated()
    }
    #if DEBUG
        func waiterCountForTesting() -> Int { waiters.count }
    #endif
    func statistics() -> RemoteImageScrollLoadSuppressionStatistics {
        RemoteImageScrollLoadSuppressionStatistics(visibleBypassCount: visibleBypassCount,
            deferredPrefetchCount: deferredPrefetchCount, activeScopeCount: activeScopes.count)
    }
    func resetDiagnostics() {
        visibleBypassCount = 0
        deferredPrefetchCount = 0
    }
    private func cancelWaiter(_ waiterID: UUID) { waiters.removeValue(forKey: waiterID)?.resume() }
    private func resumeWaitersIfAllowed() {
        guard activeScopes.isEmpty else { return }
        let continuations = Array(waiters.values)
        waiters.removeAll()
        continuations.forEach { $0.resume() }
    }
}

private struct FastScrollImageLoadSuppressionModifier: ViewModifier {
    @State private var phase: ScrollPhase = .idle
    @State private var scopeID = UUID()
    func body(content: Content) -> some View {
        content.onScrollPhaseChange { _, newPhase in phase = newPhase }.task(id: suppressesNetworkLoads ? 1 : 2) {
            await updateGate()
        }.onDisappear {
            let scopeID = scopeID
            Task { await RemoteImageLoadSuppressionGate.shared.setSuppressed(false, for: scopeID) }
        }
    }
    private var suppressesNetworkLoads: Bool {
        FastScrollImageLoadSuppressionPolicy.suppressesNetworkLoads(phase: phase)
    }
    private func updateGate() async {
        if suppressesNetworkLoads {
            guard !Task.isCancelled else { return }
            await RemoteImageLoadSuppressionGate.shared.setSuppressed(true, for: scopeID)
            return
        }
        do { try await Task.sleep(nanoseconds: FastScrollImageLoadSuppression.resumeDelayNanoseconds) } catch { return }
        guard !Task.isCancelled else { return }
        await RemoteImageLoadSuppressionGate.shared.setSuppressed(false, for: scopeID)
    }
}

extension View {
    func defersRemoteImageLoadsDuringFastScroll() -> some View { modifier(FastScrollImageLoadSuppressionModifier()) }
}
