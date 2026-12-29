import AVFoundation
import CoreText
import OSLog
import UIKit
import os

nonisolated struct DanmakuRendererTelemetrySnapshot: Sendable, Equatable, Codable {
    var activeCount = 0
    var pooledCount = 0
    var pendingCount = 0
    var deferredBusyCount = 0
    var totalPlacedCount = 0
    var syncRasterizationCount = 0
    var backgroundPrewarmCount = 0
    var resyncCount = 0
}

struct DanmakuSyncLaneAllocator {
    private(set) var scrollingFreeAt: [Double]
    private(set) var topFreeAt: [Double]
    private(set) var bottomFreeAt: [Double]
    private var scrollingCursor = 0
    init(laneCount: Int, staticLaneCount: Int? = nil) {
        let resolvedCount = max(1, laneCount)
        scrollingFreeAt = Array(repeating: 0, count: resolvedCount)
        let staticCount = max(1, staticLaneCount ?? max(resolvedCount / 3, 2))
        topFreeAt = Array(repeating: 0, count: staticCount)
        bottomFreeAt = Array(repeating: 0, count: staticCount)
    }
    func canReserveScrollingLane(at entryTime: Double, allowsOverlap: Bool) -> Bool {
        allowsOverlap || scrollingFreeAt.contains { $0 <= entryTime }
    }
    mutating func reserveScrollingLane(at entryTime: Double, reusableAt: Double, allowsOverlap: Bool) -> Int? {
        let count = scrollingFreeAt.count
        guard count > 0 else { return nil }
        for step in 0..<count {
            let lane = (scrollingCursor + step) % count
            if scrollingFreeAt[lane] <= entryTime {
                scrollingCursor = (lane + 1) % count
                scrollingFreeAt[lane] = reusableAt
                return lane
            }
        }
        guard allowsOverlap else { return nil }
        let lane = Self.earliestFreeLane(in: scrollingFreeAt)
        scrollingCursor = (lane + 1) % count
        scrollingFreeAt[lane] = max(scrollingFreeAt[lane], reusableAt)
        return lane
    }
    mutating func reserveTopLane(at startTime: Double, duration: Double, allowsOverlap: Bool) -> Int? {
        Self.reserveStaticLane(in: &topFreeAt, at: startTime, duration: duration, allowsOverlap: allowsOverlap)
    }
    mutating func reserveBottomLane(at startTime: Double, duration: Double, allowsOverlap: Bool) -> Int? {
        Self.reserveStaticLane(in: &bottomFreeAt, at: startTime, duration: duration, allowsOverlap: allowsOverlap)
    }
    mutating func markScrollingLane(_ lane: Int, reusableAt: Double) {
        if scrollingFreeAt.indices.contains(lane) { scrollingFreeAt[lane] = max(scrollingFreeAt[lane], reusableAt) }
    }
    mutating func markTopLane(_ lane: Int, freeAt: Double) {
        if topFreeAt.indices.contains(lane) { topFreeAt[lane] = max(topFreeAt[lane], freeAt) }
    }
    mutating func markBottomLane(_ lane: Int, freeAt: Double) {
        if bottomFreeAt.indices.contains(lane) { bottomFreeAt[lane] = max(bottomFreeAt[lane], freeAt) }
    }
    private static func earliestFreeLane(in pool: [Double]) -> Int {
        pool.indices.min(by: { pool[$0] < pool[$1] }) ?? 0
    }
    private static func reserveStaticLane(
        in pool: inout [Double], at startTime: Double, duration: Double, allowsOverlap: Bool) -> Int? {
        if let lane = pool.firstIndex(where: { $0 <= startTime }) {
            pool[lane] = startTime + duration
            return lane
        }
        guard allowsOverlap else { return nil }
        let lane = Self.earliestFreeLane(in: pool)
        pool[lane] = max(pool[lane], startTime + duration)
        return lane
    }
}

final class DanmakuSyncBulletLayer: CALayer {
    nonisolated override init() {
        super.init()
        setup()
    }
    nonisolated override init(layer: Any) { super.init(layer: layer) }
    nonisolated required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }
    private nonisolated func setup() {
        actions = [
            "bounds": NSNull(), "position": NSNull(), "opacity": NSNull(),
            "contents": NSNull(), "contentsScale": NSNull(), "sublayers": NSNull(),
            "hidden": NSNull(),
        ]
        contentsGravity = .resize
        allowsGroupOpacity = false
        isOpaque = false
        allowsEdgeAntialiasing = false
        minificationFilter = .linear
        magnificationFilter = .linear
    }
    func configure(image: CGImage, size: CGSize, contentsScale: CGFloat) {
        if isHidden { isHidden = false }
        bounds = CGRect(origin: .zero, size: size)
        self.contentsScale = contentsScale
        contents = image
        shouldRasterize = false
    }
    var debugContentLayerImage: CGImage? {
        guard let raw = contents, CFGetTypeID(raw as CFTypeRef) == CGImage.typeID else { return nil }
        return unsafeBitCast(raw as CFTypeRef, to: CGImage.self)
    }
    var contentLayerContentsPresent: Bool { contents != nil }
    func prepareForReuse(detachFromSuperlayer: Bool = false) {
        removeAllAnimations()
        contents = nil
        opacity = 1
        if detachFromSuperlayer {
            isHidden = false
            removeFromSuperlayer()
        } else {
            isHidden = true
        }
    }
}

nonisolated enum DanmakuGlyphRasterPolicy: Sendable {
    static let maxPixelWidth: Int = 4096
    static let maxPixelHeight: Int = 1024
    static let maxPixelArea: Int = 4096 * 512
    static let minimumEffectiveScale: CGFloat = 0.5
    static let singleInstanceCacheByteLimit: Int = 32 * 1024 * 1024
    static let singleInstanceCacheCountLimit: Int = 640
    static let sharedCacheByteLimit: Int = 36 * 1024 * 1024
    static let sharedCacheCountLimit: Int = 640
    static let maxCacheableSingleGlyphBytes: Int = 4 * 1024 * 1024

    struct ResolvedCanvas: Equatable, Sendable {
        let logicalSize: CGSize
        let pixelWidth: Int
        let pixelHeight: Int
        let effectiveScale: CGFloat
    }

    static func resolveCanvas(
        logicalWidth: CGFloat, logicalHeight: CGFloat, requestedScale: CGFloat
    ) -> ResolvedCanvas {
        let safeWidth = max(logicalWidth.isFinite ? logicalWidth : 1, 1)
        let safeHeight = max(logicalHeight.isFinite ? logicalHeight : 1, 1)
        let baseScale = max(requestedScale.isFinite ? requestedScale : 1, 1)
        let widthScale = CGFloat(maxPixelWidth) / safeWidth
        let heightScale = CGFloat(maxPixelHeight) / safeHeight
        let areaScale = sqrt(CGFloat(maxPixelArea) / (safeWidth * safeHeight))
        let effectiveScale = max(minimumEffectiveScale, min(baseScale, widthScale, heightScale, areaScale))
        let pixelWidth = min(maxPixelWidth, max(1, Int((safeWidth * effectiveScale).rounded(.up))))
        let pixelHeight = min(maxPixelHeight, max(1, Int((safeHeight * effectiveScale).rounded(.up))))
        let logicalSize = CGSize(
            width: CGFloat(pixelWidth) / effectiveScale,
            height: CGFloat(pixelHeight) / effectiveScale)
        return ResolvedCanvas(
            logicalSize: logicalSize, pixelWidth: pixelWidth,
            pixelHeight: pixelHeight, effectiveScale: effectiveScale)
    }

    static func usesSimplifiedSingleStroke(isPowerConstrained: Bool, isLoadShedding: Bool) -> Bool {
        isPowerConstrained || isLoadShedding
    }
}

nonisolated final class DanmakuPrewarmClockGate: @unchecked Sendable {
    private struct State {
        var generation: UInt64 = 0
        var mediaTime: Double = 0
        let lateEntryGrace: Double
    }

    private let lock: OSAllocatedUnfairLock<State>

    init(lateEntryGrace: Double) {
        self.lock = OSAllocatedUnfairLock(initialState: State(lateEntryGrace: lateEntryGrace))
    }

    func update(mediaTime: Double) {
        guard mediaTime.isFinite else { return }
        let clamped = max(0, mediaTime)
        lock.withLock { $0.mediaTime = clamped }
    }

    @discardableResult
    func advanceGeneration(mediaTime: Double) -> UInt64 {
        let clamped = mediaTime.isFinite ? max(0, mediaTime) : 0
        return lock.withLock { state in
            state.generation &+= 1
            state.mediaTime = clamped
            return state.generation
        }
    }

    func currentGeneration() -> UInt64 {
        lock.withLock { $0.generation }
    }

    func isCurrent(_ generation: UInt64) -> Bool {
        lock.withLock { $0.generation == generation }
    }

    func shouldRasterize(generation: UInt64, itemTime: Double) -> Bool {
        lock.withLock { state in
            guard state.generation == generation else { return false }
            return itemTime >= state.mediaTime - state.lateEntryGrace
        }
    }
}

nonisolated final class DanmakuSyncCachedText: @unchecked Sendable {
    let image: CGImage
    let size: CGSize
    let contentsScale: CGFloat
    let missingEmoteURLs: Set<URL>
    init(image: CGImage, size: CGSize, contentsScale: CGFloat = 3, missingEmoteURLs: Set<URL> = []) {
        self.image = image
        self.size = size
        self.contentsScale = contentsScale
        self.missingEmoteURLs = missingEmoteURLs
    }
}

nonisolated struct DanmakuPrewarmRawJob: Sendable {
    let key: String
    let item: DanmakuItem
    let viewportWidth: CGFloat
    let fontWeight: DanmakuFontWeightOption
    let fontScale: Double
    let scale: CGFloat
    let usesSingleStroke: Bool
    let emotes: [URL: DanmakuEmoteBitmap]
}

nonisolated final class DanmakuBoundedGlyphCache: @unchecked Sendable {
    private final class Node {
        let key: String
        var value: DanmakuSyncCachedText
        var cost: Int
        weak var prev: Node?
        var next: Node?
        init(key: String, value: DanmakuSyncCachedText, cost: Int) {
            self.key = key
            self.value = value
            self.cost = cost
        }
    }
    private struct State: @unchecked Sendable {
        var nodesByKey: [String: Node] = [:]
        var head: Node?
        var tail: Node?
        var totalCost = 0
    }
    private let totalCostLimit: Int
    private let countLimit: Int
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(totalCostLimit: Int, countLimit: Int) {
        self.totalCostLimit = max(1, totalCostLimit)
        self.countLimit = max(1, countLimit)
    }

    func object(forKey key: String) -> DanmakuSyncCachedText? {
        state.withLock { s in
            guard let node = s.nodesByKey[key] else { return nil }
            Self.moveToHead(node, state: &s)
            return node.value
        }
    }

    func setObject(_ value: DanmakuSyncCachedText, forKey key: String, cost: Int) {
        let clampedCost = max(1, cost)
        state.withLock { s in
            if let existing = s.nodesByKey[key] {
                s.totalCost += clampedCost - existing.cost
                existing.value = value
                existing.cost = clampedCost
                Self.moveToHead(existing, state: &s)
            } else {
                let node = Node(key: key, value: value, cost: clampedCost)
                s.nodesByKey[key] = node
                s.totalCost += clampedCost
                Self.insertAtHead(node, state: &s)
            }
            while (s.totalCost > totalCostLimit || s.nodesByKey.count > countLimit),
                let oldest = s.tail, oldest !== s.head
            {
                Self.remove(oldest, state: &s)
            }
        }
    }

    func removeObject(forKey key: String) {
        state.withLock { s in
            guard let node = s.nodesByKey[key] else { return }
            Self.remove(node, state: &s)
        }
    }

    func removeAllObjects() {
        state.withLock { s in
            s.nodesByKey.removeAll(keepingCapacity: false)
            s.head = nil
            s.tail = nil
            s.totalCost = 0
        }
    }

    private static func insertAtHead(_ node: Node, state: inout State) {
        node.prev = nil
        node.next = state.head
        state.head?.prev = node
        state.head = node
        if state.tail == nil { state.tail = node }
    }

    private static func moveToHead(_ node: Node, state: inout State) {
        guard state.head !== node else { return }
        if node === state.tail { state.tail = node.prev }
        node.prev?.next = node.next
        node.next?.prev = node.prev
        node.prev = nil
        node.next = state.head
        state.head?.prev = node
        state.head = node
        if state.tail == nil { state.tail = node }
    }

    private static func remove(_ node: Node, state: inout State) {
        state.nodesByKey.removeValue(forKey: node.key)
        state.totalCost -= node.cost
        if node === state.head { state.head = node.next }
        if node === state.tail { state.tail = node.prev }
        node.prev?.next = node.next
        node.next?.prev = node.prev
        node.prev = nil
        node.next = nil
    }
}

enum DanmakuSharedTextGlyphCache {
    private nonisolated(unsafe) static let cache: NSCache<NSString, DanmakuSyncCachedText> = {
        let cache = NSCache<NSString, DanmakuSyncCachedText>()
        cache.totalCostLimit = DanmakuGlyphRasterPolicy.sharedCacheByteLimit
        cache.countLimit = DanmakuGlyphRasterPolicy.sharedCacheCountLimit
        return cache
    }()
    private nonisolated static let lifecycleRegistration: Void = {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil
        ) { _ in removeAll() }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil
        ) { _ in removeAll() }
    }()
    private nonisolated struct PrewarmWorkerState {
        var pendingJobs: [DanmakuPrewarmRawJob] = []
        var pendingKeys: Set<String> = []
        var isWorkerRunning = false
        var generation: UInt64 = 0
    }
    private nonisolated static let prewarmState = OSAllocatedUnfairLock(initialState: PrewarmWorkerState())
    private nonisolated static let maxPendingPrewarmJobs = 64
    nonisolated static func object(forKey key: NSString) -> DanmakuSyncCachedText? {
        cache.object(forKey: key)
    }
    nonisolated static func setObject(_ value: DanmakuSyncCachedText, forKey key: NSString, cost: Int) {
        guard cost <= DanmakuGlyphRasterPolicy.maxCacheableSingleGlyphBytes else { return }
        _ = lifecycleRegistration
        cache.setObject(value, forKey: key, cost: cost)
    }
    nonisolated static func removeAll() {
        prewarmState.withLock { state in
            state.generation &+= 1
            state.pendingJobs.removeAll(keepingCapacity: false)
            state.pendingKeys.removeAll(keepingCapacity: false)
        }
        cache.removeAllObjects()
    }
    nonisolated static func cachedGlyphDimensionsForTesting(forKey key: String) -> (pixelWidth: Int, pixelHeight: Int, size: CGSize)? {
        guard let entry = cache.object(forKey: key as NSString) else { return nil }
        return (entry.image.width, entry.image.height, entry.size)
    }
    @MainActor static func prewarmPlainLiveItems(
        _ items: [DanmakuItem],
        settings: DanmakuSettings,
        viewportWidth: CGFloat? = nil,
        scale: CGFloat? = nil,
        usesSingleStroke: Bool? = nil,
        isPowerConstrained: Bool? = nil
    ) {
        guard !items.isEmpty else { return }
        let env = PlaybackEnvironment.current
        let resolvedPowerConstrained = isPowerConstrained ?? (env.isLowPowerModeEnabled || env.isThermallyConstrained)
        guard !resolvedPowerConstrained else { return }
        let resolvedUsesSingleStroke = usesSingleStroke ?? DanmakuGlyphRasterPolicy.usesSimplifiedSingleStroke(
            isPowerConstrained: resolvedPowerConstrained, isLoadShedding: false)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let resolvedViewportWidth = max(
            viewportWidth.flatMap { $0.isFinite && $0 > 1 ? $0 : nil } ?? scene?.screen.bounds.width ?? 430, 1)
        let resolvedScale = max(
            scale.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? scene?.screen.scale ?? 3, 1)
        let normalized = settings.normalized
        var jobs: [DanmakuPrewarmRawJob] = []
        jobs.reserveCapacity(min(items.count, 32))
        var seenKeys = Set<String>()
        for item in items {
            if jobs.count >= 32 { break }
            guard item.inlineEmotes.isEmpty, DanmakuRenderPolicy.supports(item, settings: normalized) else { continue }
            let key = DanmakuSynchronizedLayerView.cacheKey(
                for: item, viewportWidth: resolvedViewportWidth, settings: normalized,
                scale: resolvedScale, usesSingleStroke: resolvedUsesSingleStroke)
            guard seenKeys.insert(key).inserted, cache.object(forKey: key as NSString) == nil else { continue }
            jobs.append(DanmakuPrewarmRawJob(
                key: key, item: item, viewportWidth: resolvedViewportWidth,
                fontWeight: normalized.danmakuKit.fontWeight, fontScale: normalized.danmakuKit.fontScale,
                scale: resolvedScale, usesSingleStroke: resolvedUsesSingleStroke, emotes: [:]))
        }
        guard !jobs.isEmpty else { return }
        let jobsToEnqueue = jobs
        _ = lifecycleRegistration
        let shouldStartWorker: Bool = prewarmState.withLock { state in
            for job in jobsToEnqueue {
                guard state.pendingKeys.insert(job.key).inserted else { continue }
                state.pendingJobs.append(job)
            }
            if state.pendingJobs.count > maxPendingPrewarmJobs {
                let overflow = state.pendingJobs.count - maxPendingPrewarmJobs
                for dropped in state.pendingJobs.prefix(overflow) {
                    state.pendingKeys.remove(dropped.key)
                }
                state.pendingJobs.removeFirst(overflow)
            }
            guard !state.isWorkerRunning, !state.pendingJobs.isEmpty else { return false }
            state.isWorkerRunning = true
            return true
        }
        guard shouldStartWorker else { return }
        Task.detached(priority: .utility) {
            drainPrewarmQueue()
        }
    }
    private nonisolated static func drainPrewarmQueue() {
        while true {
            let next: (job: DanmakuPrewarmRawJob, generation: UInt64)? = prewarmState.withLock { state in
                guard !state.pendingJobs.isEmpty else {
                    state.isWorkerRunning = false
                    return nil
                }
                let job = state.pendingJobs.removeFirst()
                state.pendingKeys.remove(job.key)
                return (job, state.generation)
            }
            guard let (job, capturedGeneration) = next else { return }
            let nsKey = job.key as NSString
            if cache.object(forKey: nsKey) != nil { continue }
            let built = DanmakuSynchronizedLayerView.buildTextGlyph(
                item: job.item, viewportWidth: job.viewportWidth, fontWeight: job.fontWeight,
                fontScale: job.fontScale, scale: job.scale, cachedEmotes: [:],
                usesSingleStroke: job.usesSingleStroke)
            let stillValid = prewarmState.withLock { $0.generation == capturedGeneration }
            guard stillValid else { continue }
            setObject(
                built.cached, forKey: nsKey,
                cost: built.cached.image.bytesPerRow * built.cached.image.height)
        }
    }
}
