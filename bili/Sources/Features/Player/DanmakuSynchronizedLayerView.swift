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
    override init() {
        super.init()
        setup()
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }
    private func setup() {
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
    static let singleInstanceCacheByteLimit: Int = 96 * 1024 * 1024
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

private nonisolated final class DanmakuPrewarmClockGate: @unchecked Sendable {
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

private nonisolated final class DanmakuSyncCachedText: @unchecked Sendable {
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

private nonisolated struct DanmakuPrewarmRawJob: Sendable {
    let key: String
    let item: DanmakuItem
    let viewportWidth: CGFloat
    let fontWeight: DanmakuFontWeightOption
    let fontScale: Double
    let scale: CGFloat
    let usesSingleStroke: Bool
    let emotes: [URL: DanmakuEmoteBitmap]
}

private nonisolated final class DanmakuBoundedGlyphCache: @unchecked Sendable {
    private final class Node {
        let key: String
        var value: DanmakuSyncCachedText
        var cost: Int
        var prev: Node?
        var next: Node?
        init(key: String, value: DanmakuSyncCachedText, cost: Int) {
            self.key = key
            self.value = value
            self.cost = cost
        }
    }
    private struct State {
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
    private nonisolated static let cache: NSCache<NSString, DanmakuSyncCachedText> = {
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
    private nonisolated static let generationLock = OSAllocatedUnfairLock(initialState: UInt64(0))
    nonisolated fileprivate static func object(forKey key: NSString) -> DanmakuSyncCachedText? {
        cache.object(forKey: key)
    }
    nonisolated fileprivate static func setObject(_ value: DanmakuSyncCachedText, forKey key: NSString, cost: Int) {
        guard cost <= DanmakuGlyphRasterPolicy.maxCacheableSingleGlyphBytes else { return }
        _ = lifecycleRegistration
        cache.setObject(value, forKey: key, cost: cost)
    }
    nonisolated static func removeAll() {
        generationLock.withLock { $0 &+= 1 }
        cache.removeAllObjects()
    }
    nonisolated static func cachedGlyphDimensionsForTesting(forKey key: String) -> (pixelWidth: Int, pixelHeight: Int, size: CGSize)? {
        guard let entry = cache.object(forKey: key as NSString) else { return nil }
        return (entry.image.width, entry.image.height, entry.size)
    }
    @MainActor static func prewarmPlainLiveItems(_ items: [DanmakuItem], settings: DanmakuSettings) {
        guard !items.isEmpty else { return }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let viewportWidth = max(scene?.screen.bounds.width ?? 430, 1)
        let scale = max(scene?.screen.scale ?? 3, 1)
        let normalized = settings.normalized
        var jobs: [DanmakuPrewarmRawJob] = []
        jobs.reserveCapacity(min(items.count, 32))
        var seenKeys = Set<String>()
        for item in items {
            if jobs.count >= 32 { break }
            guard item.inlineEmotes.isEmpty, DanmakuRenderPolicy.supports(item, settings: normalized) else { continue }
            let key = DanmakuSynchronizedLayerView.cacheKey(
                for: item, viewportWidth: viewportWidth, settings: normalized, scale: scale)
            guard seenKeys.insert(key).inserted, cache.object(forKey: key as NSString) == nil else { continue }
            jobs.append(DanmakuPrewarmRawJob(
                key: key, item: item, viewportWidth: viewportWidth,
                fontWeight: normalized.danmakuKit.fontWeight, fontScale: normalized.danmakuKit.fontScale,
                scale: scale, usesSingleStroke: false, emotes: [:]))
        }
        guard !jobs.isEmpty else { return }
        _ = lifecycleRegistration
        let capturedGeneration = generationLock.withLock { $0 }
        Task.detached(priority: .userInitiated) {
            for job in jobs {
                guard generationLock.withLock({ $0 == capturedGeneration }) else { return }
                let nsKey = job.key as NSString
                if cache.object(forKey: nsKey) != nil { continue }
                let built = DanmakuSynchronizedLayerView.buildTextGlyph(
                    item: job.item, viewportWidth: job.viewportWidth, fontWeight: job.fontWeight,
                    fontScale: job.fontScale, scale: job.scale, cachedEmotes: [:])
                guard generationLock.withLock({ $0 == capturedGeneration }) else { return }
                setObject(
                    built.cached, forKey: nsKey,
                    cost: built.cached.image.bytesPerRow * built.cached.image.height)
            }
        }
    }
}

@MainActor final class DanmakuSynchronizedLayerView: UIView {
    private enum DanmakuSyncMode: Equatable { case scroll, top, bottom }
    private enum ItemSchedulingOutcome { case placed, skipped, busy }
    private struct SyncActiveEntry {
        let layer: DanmakuSyncBulletLayer
        let mode: DanmakuSyncMode
        var lane: Int
        let size: CGSize
        let startTime, endTime: Double
        let item: DanmakuItem
        var missingEmoteURLs: Set<URL>
    }
    private struct SyncLayoutParameters: Equatable {
        let laneHeight: CGFloat
        let scrollLaneCount, staticLaneCount: Int
        let contentFrame: CGRect
        let opacity: CGFloat
    }
    private struct SyncFilterPolicy: Equatable {
        let enablesFloating, enablesTop, enablesBottom, blocksColorful: Bool
        init(settings: DanmakuKitRenderSettings) {
            self.enablesFloating = settings.enablesFloating
            self.enablesTop = settings.enablesTop
            self.enablesBottom = settings.enablesBottom
            self.blocksColorful = settings.blocksColorful
        }
    }
    private static let schedulerInterval: Double = 0.25
    private static let standaloneSchedulerTolerance: TimeInterval = 0.08
    private static let schedulingLookAhead: Double = 2
    private static let speculativeLookAheadThreshold: Double = 0.45
    private static let maxSpeculativePlacementsPerTick = 8
    private static let pacingContinuationInterval: Duration = .milliseconds(24)
    private static let prewarmLookAhead: Double = 8.0
    private static let prewarmCoalesceLeadThreshold: Double = 4.5
    private static let minimumCoalescedPrewarmBatchCount = 6
    private static let maximumPrewarmItemsPerPass = 48
    private static let maximumUrgentSyncRasterizationsPerTick = 2
    private static let maximumUrgentPassDuration: CFTimeInterval = 0.0035
    private static let maximumUrgentBackfillPrewarmCount = 56
    private static let maximumPrewarmWindowItemsFloor = 64
    private static let maximumPrewarmWindowItemsCeiling = 80
    private static let minimumRollingStartInterval: Double = 0.01
    private static let seekResyncThreshold: Double = 1.25
    private static let backwardSeekResyncThreshold: Double = 0.35
    private static let playerClockDriftDeadband: Double = 0.20
    private static let playerClockSlewReleaseThreshold: Double = 0.03
    private static let playerClockMaxSlewFraction: Double = 0.04
    private static let playerClockMinSlewFraction: Double = 0.015
    private static let recycleGrace: Double = 0.2
    private static let lateEntryGrace: Double = 3
    private static let maximumPooledLayers = 96
    private static let emoteRetryCooldown: Duration = .seconds(15)
    private var configuration: DanmakuOverlayConfiguration?
    private var layoutParameters: SyncLayoutParameters?
    private var lastAppliedMaxVisibleCount: Int?
    private var lastAppliedFilterPolicy: SyncFilterPolicy?
    private var lastAppliedItemsRevision: Int?
    private var lastAppliedMergeDuplicates = false
    private var lastAppliedEffectiveLoadShedding = false
    private var lastAppliedPreferredFrameRate: DanmakuFrameRateOption = .fps60
    private var viewportWidth: CGFloat { max(bounds.width, 1) }
    private var clockMode: DanmakuTimelineClockMode = .avPlayer
    private weak var playbackPlayer: AVPlayer?
    private weak var attachedPlayerItem: AVPlayerItem?
    private var currentItemObservation: NSKeyValueObservation?
    private var playerTimeControlObservation: NSKeyValueObservation?
    private var playerRateObservation: NSKeyValueObservation?
    private var timeObserver: Any?
    private weak var timeObserverPlayer: AVPlayer?
    private var timeJumpObserver: NSObjectProtocol?
    private var playbackStalledObserver: NSObjectProtocol?
    private var memoryWarningObserver: NSObjectProtocol?
    private var backgroundObserver: NSObjectProtocol?
    private var foregroundObserver: NSObjectProtocol?
    private var activePrewarmTasks: [UUID: Task<Void, Never>] = [:]
    private var inFlightPrewarmKeys: Set<String> = []
    private let backgroundPrewarmCountLock = OSAllocatedUnfairLock(initialState: 0)
    private let prewarmAbortedExpiredCountLock = OSAllocatedUnfairLock(initialState: 0)
    private let prewarmClockGate = DanmakuPrewarmClockGate(lateEntryGrace: lateEntryGrace)
    private var activeEmoteLoadTasks: [URL: Task<Void, Never>] = [:]
    private var incompleteCacheKeysByURL: [URL: Set<String>] = [:]
    private var failedEmoteCooldownByURL: [URL: ContinuousClock.Instant] = [:]
    private var playerClockLayer: CALayer?
    private var playerAnchorLogicalTime: Double = 0
    private var playerAnchorHostTime: CFTimeInterval = 0
    private var playerClockIsPlaying = false
    private var playerClockRate: Double = 1
    private var playerClockEffectiveRate: Double = 1
    private var hasPlayerTimeAnchor = false
    private var standaloneClockLayer: CALayer?
    private var standaloneSchedulerTimer: Timer?
    private var standaloneAnchorLogicalTime: Double = 0
    private var standaloneAnchorHostTime: CFTimeInterval = 0
    private var standaloneIsPlaying = false
    private var standalonePlaybackRate: Double = 1
    private var hasStandaloneTimeAnchor = false
    private var containerLayer: CALayer?
    private var rawSortedItems: [DanmakuItem] = []
    private var sortedItems: [DanmakuItem] = []
    private enum ActiveSmartMaskMode: Equatable { case disabled, cloud }
    private let maskLoader = DanmakuSmartMaskStreamLoader()
    private var lastAppliedMaskMode: ActiveSmartMaskMode = .disabled
    private var installedSmartMaskSegmentIndices: Set<Int> = []
    private var activeSmartMaskVectorViewBox: CGSize?
    private var activeSmartMaskUsesBitmap = false
    private var maskHostLayer: CALayer?
    private var maskShapeLayer: CAShapeLayer?
    private var maskBitmapLayer: CALayer?
    private var maskOuterBars: [CALayer] = []
    private var lastAppliedMaskFramePTS: UInt64?
    private var lastAppliedMaskBounds: CGRect = .zero
    private var lastAppliedMaskAspectRatio: CGFloat?
    private var lastAppliedMaskPictureRect: CGRect?
    private var cursor = 0
    private var laneAllocator = DanmakuSyncLaneAllocator(laneCount: 14)
    private var activeEntries: [SyncActiveEntry] = []
    private var layerPool: [DanmakuSyncBulletLayer] = []
    private var materializedAheadIds: Set<String> = []
    private var scratchRollingStarts: [Double] = []
    private var lastObservedPlaybackTime: Double?
    private var lastRemappedParameters: SyncLayoutParameters?
    private var lastLayoutSize: CGSize = .zero
    private var lastPrewarmedHorizon: Double?
    private var lastPrewarmSignature: Int?
    private var pacingContinuationTask: Task<Void, Never>?
    private var isTransitioning = false
    private(set) var isLoadSheddingValue = false
    private let textCache = DanmakuBoundedGlyphCache(
        totalCostLimit: DanmakuGlyphRasterPolicy.singleInstanceCacheByteLimit,
        countLimit: DanmakuGlyphRasterPolicy.singleInstanceCacheCountLimit)
    private var activeTimelineLayer: CALayer? { playerClockLayer ?? standaloneClockLayer }
    var cachedEmoteImageProvider: (URL) -> UIImage? = { BiliEmoteImageStore.shared.cachedImage(for: $0) }
    var loadEmoteImageHandler: (URL) async -> UIImage? = { await BiliEmoteImageStore.shared.image(for: $0) }
    var isSyncLayerInstalled: Bool { playerClockLayer != nil }
    var isStandaloneClockInstalled: Bool { standaloneClockLayer != nil }
    var debugHasActiveStandaloneScheduler: Bool { standaloneSchedulerTimer != nil }
    var debugHasActivePlayerTimeObserver: Bool { timeObserver != nil }
    var debugStandaloneClockLayer: CALayer? { standaloneClockLayer }
    var debugPlayerClockLayer: CALayer? { playerClockLayer }
    private(set) var debugPlayerClockReanchorCount = 0
    var debugPlayerClockEffectiveRate: Double { playerClockEffectiveRate }
    var debugPlayerClockSnapshotProvider: (() -> (mediaTime: Double, isAdvancing: Bool, rate: Double))?
    var debugDisplayMaximumFPSOverride: Int?
    var debugFirstStaticAnimationFrameRateRange: CAFrameRateRange? {
        activeEntries.lazy.compactMap { $0.layer.animation(forKey: "danmaku.sync.visibility")?.preferredFrameRateRange }.first
    }
    var debugIsSmartMaskApplied: Bool { containerLayer?.mask != nil }
    var debugContainerLayerForMaskTest: CALayer? { containerLayer }
    var debugSmartMaskOuterBarCount: Int { maskOuterBars.count }
    var debugHasActiveSmartMaskTimer: Bool { false }
    var debugInstalledSmartMaskSegmentCount: Int { installedSmartMaskSegmentIndices.count }
    var debugHasOfflineSmartMaskAnimation: Bool {
        (maskShapeLayer?.animationKeys()?.isEmpty == false) || (maskBitmapLayer?.animationKeys()?.isEmpty == false)
    }
    var debugSmartMaskShapePathBounds: CGRect? { maskShapeLayer?.path?.boundingBoxOfPath }
    var debugSmartMaskShapeAffineTransform: CGAffineTransform? { maskShapeLayer?.affineTransform() }
    var debugPrewarmAbortedExpiredCount: Int { prewarmAbortedExpiredCountLock.withLock { $0 } }
    var debugSmartMaskModeName: String {
        switch resolvedSmartMaskMode {
        case .disabled: "disabled"
        case .cloud: "cloud"
        }
    }
    func debugConfigureMaskRangeFetcher(_ fetcher: ((URL, ClosedRange<UInt64>?) async throws -> Data)?) {
        maskLoader.rangeDataFetcher = fetcher
    }
    func debugApplySmartMaskFrameForTesting(_ frame: DanmakuMaskDecodedFrame) {
        applySmartMaskFrame(frame)
    }
    var debugResolvedPlaybackTime: Double { resolvedPlaybackTime() }
    var activeDanmakuCount: Int { activeEntries.count }
    var pooledLayerCount: Int { layerPool.count }
    private(set) var debugSynchronousTextRasterizationCount = 0
    private(set) var debugPlacedBulletCount = 0
    private(set) var debugLastPassBusyCount = 0
    private(set) var debugResyncCount = 0
    private(set) var debugDispatchedPrewarmBatchCount = 0
    var debugBackgroundPrewarmRasterizationCount: Int { backgroundPrewarmCountLock.withLock { $0 } }
    var telemetrySnapshot: DanmakuRendererTelemetrySnapshot {
        DanmakuRendererTelemetrySnapshot(
            activeCount: activeEntries.count,
            pooledCount: layerPool.count,
            pendingCount: debugPendingDanmakuCount,
            deferredBusyCount: debugLastPassBusyCount,
            totalPlacedCount: debugPlacedBulletCount,
            syncRasterizationCount: debugSynchronousTextRasterizationCount,
            backgroundPrewarmCount: debugBackgroundPrewarmRasterizationCount,
            resyncCount: debugResyncCount)
    }
    var debugContainerAllowsGroupOpacity: Bool? { containerLayer?.allowsGroupOpacity }
    var debugTimelineAllowsGroupOpacity: Bool? { activeTimelineLayer?.allowsGroupOpacity }
    var debugFirstActiveBulletSublayerCount: Int? { activeEntries.first.map { $0.layer.sublayers?.count ?? 0 } }
    var debugPendingDanmakuCount: Int { max(0, sortedItems.count - cursor) }
    var debugScrollLaneCount: Int { layoutParameters?.scrollLaneCount ?? 0 }
    var debugContentFrameHeight: CGFloat { layoutParameters?.contentFrame.height ?? 0 }
    var debugContentFrame: CGRect? { layoutParameters?.contentFrame }
    func debugIsTextCached(for item: DanmakuItem, settings: DanmakuSettings) -> Bool {
        let usesSingleStroke = configuration.map { resolvedUsesSingleStroke(for: $0) } ?? false
        return textCache.object(
            forKey: Self.cacheKey(
                for: item, viewportWidth: max(viewportWidth, 1), settings: settings.normalized,
                scale: resolvedDisplayScale, usesSingleStroke: usesSingleStroke)) != nil
    }
    func debugCachedTextHasMissingEmotes(for item: DanmakuItem, settings: DanmakuSettings) -> Bool? {
        let usesSingleStroke = configuration.map { resolvedUsesSingleStroke(for: $0) } ?? false
        let key = Self.cacheKey(
            for: item, viewportWidth: max(viewportWidth, 1), settings: settings.normalized,
            scale: resolvedDisplayScale, usesSingleStroke: usesSingleStroke)
        return textCache.object(forKey: key).map { !$0.missingEmoteURLs.isEmpty }
    }
    func debugActiveBulletContents(for itemID: String) -> CGImage? {
        activeEntries.first { $0.item.id == itemID }?.layer.debugContentLayerImage
    }
    func debugActiveBulletFrame(for itemID: String) -> CGRect? {
        activeEntries.first { $0.item.id == itemID }?.layer.frame
    }
    var debugPooledLayersAttachedAndHiddenCount: Int {
        guard let containerLayer else { return 0 }
        return layerPool.count { $0.superlayer === containerLayer && $0.isHidden }
    }
    var debugContainerSublayerCount: Int { containerLayer?.sublayers?.count ?? 0 }
    func debugScheduleForTesting(at now: Double) {
        guard isRenderingActive, activeTimelineLayer != nil else { return }
        lastObservedPlaybackTime = now
        recycleExpiredLayers(at: now)
        scheduleItems(through: now + Self.schedulingLookAhead, currentTime: now, respectSpeculativeBudget: false)
    }
    func debugTickSchedulerForTesting(at now: Double) {
        handleSchedulerTick(at: now)
    }
    func debugResynchronizeForTesting(at now: Double) { resynchronizePresentation(at: now) }
    var debugFirstScrollAnimationBeginTime: Double? {
        activeEntries.lazy.compactMap { $0.layer.animation(forKey: "danmaku.sync.scroll")?.beginTime }.first
    }
    var debugFirstScrollAnimationFrameRateRange: CAFrameRateRange? {
        activeEntries.lazy.compactMap { $0.layer.animation(forKey: "danmaku.sync.scroll")?.preferredFrameRateRange }.first
    }
    var debugScrollAnimationBeginTimes: [Double] {
        activeEntries.compactMap { $0.layer.animation(forKey: "danmaku.sync.scroll")?.beginTime }.sorted()
    }
    var debugLayerSummary: String {
        let bullet = activeEntries.first?.layer
        return ["syncFrame=\(activeTimelineLayer?.frame ?? .zero)", "containerFrame=\(containerLayer?.frame ?? .zero)",
            "bounds=\(bounds)", "active=\(activeEntries.count)", "pending=\(debugPendingDanmakuCount)",
            "bulletFrame=\(bullet?.frame ?? .zero)", "presentationFrame=\(bullet?.presentation()?.frame ?? .zero)",
            "bulletOpacity=\(bullet?.opacity ?? -1)", "bulletContents=\(bullet?.contentLayerContentsPresent ?? false)",
            "animKeys=\((bullet?.animationKeys() ?? []).joined(separator: ","))",
            "playerTime=\(String(format: "%.2f", resolvedPlaybackTime()))", ].joined(separator: " ")
    }
    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        clipsToBounds = true
        layer.allowsGroupOpacity = false
        scratchRollingStarts.reserveCapacity(256)
        maskLoader.onDataReady = { [weak self] in self?.refreshSmartMaskFrameIfNeeded() }
        maskLoader.onPermanentFailure = { [weak self] in self?.updateSmartMaskActivity() }
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.textCache.removeAllObjects()
                self?.layerPool.removeAll(keepingCapacity: false)
                self?.maskLoader.clearCache()
                DanmakuSharedTextGlyphCache.removeAll()
            }
        }
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.textCache.removeAllObjects()
                self?.layerPool.removeAll(keepingCapacity: false)
                self?.maskLoader.clearCache()
                self?.updateSmartMaskActivity()
            }
        }
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleWillEnterForeground()
            }
        }
    }
    required init?(coder: NSCoder) { nil }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            DanmakuStabilityInspector.shared.registerRenderer(self)
        } else {
            DanmakuStabilityInspector.shared.unregisterRenderer(self)
        }
        updateRenderingActivity()
        if window != nil {
            syncSmartMaskConfiguration()
            updateSmartMaskActivity()
        }
    }
    private var resolvedDisplayScale: CGFloat {
        if let scale = window?.windowScene?.screen.scale, scale > 0 { return scale }
        let traitScale = traitCollection.displayScale
        return traitScale > 0 ? traitScale : 3
    }
    deinit {
        MainActor.assumeIsolated {
            if let memoryWarningObserver { NotificationCenter.default.removeObserver(memoryWarningObserver) }
            memoryWarningObserver = nil
            if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
            backgroundObserver = nil
            if let foregroundObserver { NotificationCenter.default.removeObserver(foregroundObserver) }
            foregroundObserver = nil
            cancelEmoteLoads()
            currentItemObservation?.invalidate()
            currentItemObservation = nil
            playerTimeControlObservation?.invalidate()
            playerTimeControlObservation = nil
            playerRateObservation?.invalidate()
            playerRateObservation = nil
            teardownRendering()
            maskLoader.reset()
        }
    }
    func apply(configuration: DanmakuOverlayConfiguration) {
        let workStart = DanmakuStabilityInspector.beginMainThreadWorkSample()
        defer { DanmakuStabilityInspector.endMainThreadWorkSample(workStart) }
        let previousParameters = layoutParameters
        let previousMaxVisibleCount = lastAppliedMaxVisibleCount
        let nextMaxVisibleCount = configuration.settings.danmakuKit.normalizedMaxVisibleCount
        let previousFilterPolicy = lastAppliedFilterPolicy
        let nextFilterPolicy = SyncFilterPolicy(settings: configuration.settings.danmakuKit)
        let filterPolicyChanged = previousFilterPolicy.map { $0 != nextFilterPolicy } ?? false
        let nextMergeDuplicates = configuration.settings.danmakuKit.mergesDuplicateDanmaku
        let mergePolicyChanged = nextMergeDuplicates != lastAppliedMergeDuplicates
        self.configuration = configuration
        self.lastAppliedMaxVisibleCount = nextMaxVisibleCount
        self.lastAppliedFilterPolicy = nextFilterPolicy
        self.lastAppliedMergeDuplicates = nextMergeDuplicates
        let previousEffectiveLoadShedding = lastAppliedEffectiveLoadShedding
        let nextEffectiveLoadShedding = isEffectiveLoadShedding(for: configuration)
        lastAppliedEffectiveLoadShedding = nextEffectiveLoadShedding
        let previousPreferredFrameRate = lastAppliedPreferredFrameRate
        let nextPreferredFrameRate = configuration.settings.normalized.danmakuKit.preferredFrameRate
        lastAppliedPreferredFrameRate = nextPreferredFrameRate
        isLoadSheddingValue = configuration.isLoadShedding
        let parameters = resolveLayoutParameters(for: configuration)
        let parametersChanged = parameters != previousParameters
        if parametersChanged { layoutParameters = parameters }
        applyContainerOpacity(parameters: parameters)
        guard configuration.isEnabled, configuration.hasPresentedPlayback else {
            if parametersChanged { rebuildAllocatorIfNeeded(parameters: parameters) }
            hasStandaloneTimeAnchor = false
            lastAppliedItemsRevision = nil
            rawSortedItems = []
            sortedItems = []
            maskLoader.configure(maskInfo: nil)
            detachSmartMaskLayer()
            restartSchedulingAtPlaybackTime()
            updateRenderingActivity()
            updateSmartMaskActivity()
            return }
        let didStandaloneTimeJump = syncStandaloneClock(
            currentTime: configuration.currentTime, isPlaying: configuration.isPlaying,
            playbackRate: configuration.playbackRate)
        let didPlayerTimeJump = (clockMode == .avPlayer && playerClockLayer != nil) ? syncPlayerClock() : false
        let didTimeJump = didStandaloneTimeJump || didPlayerTimeJump
        let itemsChanged: Bool
        if lastAppliedItemsRevision == configuration.itemsRevision {
            itemsChanged = false
        } else {
            lastAppliedItemsRevision = configuration.itemsRevision
            let mergeResult = Self.mergedByIdTrackingChanges(
                current: rawSortedItems, incoming: configuration.items,
                incomingIsSortedUnique: configuration.itemsAreSortedUnique)
            rawSortedItems = mergeResult.items
            itemsChanged = mergeResult.didChange
            if itemsChanged {
                if nextMergeDuplicates {
                    if !mergePolicyChanged, mergeResult.appendedTailCount > 0, !sortedItems.isEmpty,
                        rawSortedItems.count >= mergeResult.appendedTailCount
                    {
                        let tailStart = rawSortedItems.count - mergeResult.appendedTailCount
                        sortedItems = DanmakuDuplicateMerger.mergeAppendingTail(
                            existingMerged: sortedItems, tail: rawSortedItems[tailStart...])
                    } else {
                        sortedItems = DanmakuDuplicateMerger.merge(rawSortedItems)
                    }
                } else {
                    sortedItems = rawSortedItems
                }
                pruneExpiredHistoryIfNeeded(currentTime: resolvedPlaybackTime())
                if let firstInserted = mergeResult.firstInsertedTime, let horizon = lastPrewarmedHorizon,
                    firstInserted <= horizon
                {
                    lastPrewarmedHorizon = nil
                }
            } else if mergePolicyChanged {
                sortedItems = nextMergeDuplicates ? DanmakuDuplicateMerger.merge(rawSortedItems) : rawSortedItems
            }
        }
        if mergePolicyChanged && !itemsChanged {
            sortedItems = nextMergeDuplicates ? DanmakuDuplicateMerger.merge(rawSortedItems) : rawSortedItems
        }
        if itemsChanged {
            prewarmClockGate.advanceGeneration(mediaTime: resolvedPlaybackTime())
        }
        if sortedItems.isEmpty || (previousMaxVisibleCount.map { nextMaxVisibleCount < $0 } ?? false) || mergePolicyChanged {
            if parametersChanged { rebuildAllocatorIfNeeded(parameters: parameters) }
            restartSchedulingAtPlaybackTime()
        } else if didTimeJump, activeTimelineLayer != nil {
            if parametersChanged { rebuildAllocatorIfNeeded(parameters: parameters) }
            resynchronizePresentation(at: resolvedPlaybackTime())
        } else if filterPolicyChanged {
            reconcileActiveEntriesForFilterPolicyChange(configuration: configuration, parameters: parameters)
            if parametersChanged { relayoutActiveEntriesForGeometryChange() }
        } else if parametersChanged {
            relayoutActiveEntriesForGeometryChange()
        } else if let previousMaxVisibleCount, nextMaxVisibleCount > previousMaxVisibleCount, isRenderingActive,
            activeTimelineLayer != nil {
            let now = resolvedPlaybackTime()
            positionCursor(at: now)
            scheduleItems(through: now + Self.schedulingLookAhead, currentTime: now)
        } else if itemsChanged {
            let now = resolvedPlaybackTime()
            positionCursor(at: now)
            let hasPendingSelfSent = cursor < sortedItems.count
                && sortedItems[cursor...].contains { $0.isSelfSent && !materializedAheadIds.contains($0.id) }
            let shouldScheduleImmediately = clockMode == .standalone || hasPendingSelfSent
            if shouldScheduleImmediately, isRenderingActive, activeTimelineLayer != nil {
                scheduleItems(through: now + Self.schedulingLookAhead, currentTime: now)
            } else if isRenderingActive {
                prewarmUpcomingTextCache(after: now + Self.schedulingLookAhead, through: now + Self.prewarmLookAhead,
                    configuration: configuration)
            }
        } else if activeTimelineLayer == nil { updateRenderingActivity() }
        if (previousEffectiveLoadShedding != nextEffectiveLoadShedding
            || previousPreferredFrameRate != nextPreferredFrameRate),
            !activeEntries.isEmpty, isRenderingActive, activeTimelineLayer != nil
        {
            refreshActiveAnimationFrameRateRanges(for: configuration)
        }
        updateRenderingActivity()
        syncSmartMaskConfiguration()
        updateSmartMaskActivity()
    }
    private func pruneExpiredHistoryIfNeeded(currentTime: Double) {
        guard rawSortedItems.count > 400, currentTime > 30 else { return }
        let cutoff = currentTime - 24
        guard let first = rawSortedItems.first, first.time < cutoff else { return }
        var low = 0
        var high = rawSortedItems.count
        while low < high {
            let mid = (low + high) / 2
            if rawSortedItems[mid].time < cutoff { low = mid + 1 } else { high = mid }
        }
        let rawDropCount = low
        guard rawDropCount > 0 else { return }

        let activeIDs = Set(activeEntries.map(\.item.id))
        var preservedRawPrefix: [DanmakuItem] = []
        for idx in 0..<rawDropCount {
            let item = rawSortedItems[idx]
            if activeIDs.contains(item.id) {
                preservedRawPrefix.append(item)
            } else {
                materializedAheadIds.remove(item.id)
            }
        }
        var nextRaw = preservedRawPrefix
        nextRaw.reserveCapacity(preservedRawPrefix.count + (rawSortedItems.count - rawDropCount))
        nextRaw.append(contentsOf: rawSortedItems[rawDropCount...])
        let mergedDiffersFromRaw = sortedItems.count != rawSortedItems.count
        rawSortedItems = nextRaw

        if mergedDiffersFromRaw {
            var sLow = 0
            var sHigh = sortedItems.count
            while sLow < sHigh {
                let sMid = (sLow + sHigh) / 2
                if sortedItems[sMid].time < cutoff { sLow = sMid + 1 } else { sHigh = sMid }
            }
            if sLow > 0 {
                var preservedSortedPrefix: [DanmakuItem] = []
                for idx in 0..<sLow {
                    let item = sortedItems[idx]
                    if activeIDs.contains(item.id) {
                        preservedSortedPrefix.append(item)
                    } else {
                        materializedAheadIds.remove(item.id)
                    }
                }
                var nextSorted = preservedSortedPrefix
                nextSorted.reserveCapacity(preservedSortedPrefix.count + (sortedItems.count - sLow))
                nextSorted.append(contentsOf: sortedItems[sLow...])
                sortedItems = nextSorted
            }
        } else {
            sortedItems = nextRaw
        }
        positionCursor(at: currentTime)
    }
    nonisolated static func mergedById(current: [DanmakuItem], incoming: [DanmakuItem]) -> [DanmakuItem] {
        mergedByIdTrackingChanges(current: current, incoming: incoming).items
    }
    nonisolated static func mergedByIdTrackingChanges(
        current: [DanmakuItem], incoming: [DanmakuItem], incomingIsSortedUnique: Bool = false
    ) -> (items: [DanmakuItem], didChange: Bool, firstInsertedTime: Double?, appendedTailCount: Int) {
        if current.isEmpty {
            if incomingIsSortedUnique && isSortedByTime(incoming) {
                return (incoming, !incoming.isEmpty, incoming.first?.time, 0)
            }
            let sortedIncoming = isSortedByTime(incoming) ? incoming : incoming.sorted { $0.time < $1.time }
            var seen = Set<String>()
            seen.reserveCapacity(sortedIncoming.count)
            let deduped = sortedIncoming.filter { seen.insert($0.id).inserted }
            return (deduped, !deduped.isEmpty, deduped.first?.time, 0)
        }
        if !incoming.isEmpty, incomingIsSortedUnique, isSortedByTime(incoming), let firstIncoming = incoming.first,
            let lastCurrent = current.last
        {
            let currentSuffixStart: Int? = {
                if firstIncoming.time > lastCurrent.time { return current.count }
                var low = 0
                var high = current.count
                while low < high {
                    let mid = (low + high) / 2
                    if current[mid].time < firstIncoming.time { low = mid + 1 } else { high = mid }
                }
                var probe = low
                while probe < current.count, current[probe].time == firstIncoming.time {
                    if current[probe].id == firstIncoming.id { return probe }
                    probe += 1
                }
                return nil
            }()
            if let currentSuffixStart {
                let overlapCount = current.count - currentSuffixStart
                if overlapCount <= incoming.count,
                    (0..<overlapCount).allSatisfy({ current[currentSuffixStart + $0].id == incoming[$0].id })
                {
                    if overlapCount == incoming.count { return (current, false, nil, 0) }
                    let tail = incoming[overlapCount...]
                    if let firstTail = tail.first, firstTail.time >= lastCurrent.time {
                        if firstTail.time > lastCurrent.time {
                            var result = current
                            result.reserveCapacity(currentSuffixStart + incoming.count)
                            result.append(contentsOf: tail)
                            return (result, true, firstTail.time, result.count - current.count)
                        }
                        var boundaryIDs = Set<String>()
                        var back = current.count - 1
                        while back >= 0, current[back].time == lastCurrent.time {
                            boundaryIDs.insert(current[back].id)
                            back -= 1
                        }
                        var result = current
                        result.reserveCapacity(currentSuffixStart + incoming.count)
                        var firstAppendedTime: Double?
                        for item in tail where !boundaryIDs.contains(item.id) {
                            if firstAppendedTime == nil { firstAppendedTime = item.time }
                            result.append(item)
                        }
                        let appendedCount = result.count - current.count
                        return (result, appendedCount > 0, firstAppendedTime, appendedCount)
                    }
                }
            }
        }
        if !incoming.isEmpty, incoming.count >= current.count, let lastCurrent = current.last,
            incoming.first?.id == current.first?.id, incoming[current.count - 1].id == lastCurrent.id,
            zip(current, incoming).allSatisfy({ $0.id == $1.id })
        {
            if incoming.count == current.count { return (current, false, nil, 0) }
            let tail = incoming[current.count...]
            if let firstTail = tail.first, firstTail.time >= lastCurrent.time, isSortedByTime(Array(tail)) {
                var seen = Set<String>(minimumCapacity: incoming.count)
                for item in current { seen.insert(item.id) }
                var result = current
                result.reserveCapacity(incoming.count)
                var firstAppendedTime: Double?
                for item in tail where seen.insert(item.id).inserted {
                    if firstAppendedTime == nil { firstAppendedTime = item.time }
                    result.append(item)
                }
                let appendedCount = result.count - current.count
                return (result, appendedCount > 0, firstAppendedTime, appendedCount)
            }
        }
        let sortedIncoming =
            (incomingIsSortedUnique || isSortedByTime(incoming)) ? incoming : incoming.sorted { $0.time < $1.time }
        let sortedCurrent = isSortedByTime(current) ? current : current.sorted { $0.time < $1.time }
        var seen = Set<String>()
        seen.reserveCapacity(sortedCurrent.count + sortedIncoming.count)
        var merged: [DanmakuItem] = []
        merged.reserveCapacity(sortedCurrent.count + sortedIncoming.count)
        var i = 0
        var j = 0
        while i < sortedCurrent.count, j < sortedIncoming.count {
            if sortedCurrent[i].time <= sortedIncoming[j].time {
                if seen.insert(sortedCurrent[i].id).inserted { merged.append(sortedCurrent[i]) }
                i += 1
            } else {
                if seen.insert(sortedIncoming[j].id).inserted { merged.append(sortedIncoming[j]) }
                j += 1
            }
        }
        for item in sortedCurrent[i...] where seen.insert(item.id).inserted { merged.append(item) }
        for item in sortedIncoming[j...] where seen.insert(item.id).inserted { merged.append(item) }
        let didChange = merged.count != current.count || !zip(merged, current).allSatisfy { $0.id == $1.id }
        return (merged, didChange, didChange ? merged.first?.time : nil, 0)
    }
    private nonisolated static func isSortedByTime(_ items: [DanmakuItem]) -> Bool {
        guard items.count > 1 else { return true }
        for index in 1..<items.count where items[index].time < items[index - 1].time { return false }
        return true
    }
    func synchronizePlaybackTime(_ time: TimeInterval, force: Bool) {
        switch clockMode {
        case .avPlayer: guard playerClockLayer != nil else { return }
            let snapshotTime = resolvedPlayerSnapshot().mediaTime
            let sanitized = time.isFinite ? max(0, time) : snapshotTime
            let targetTime = abs(snapshotTime - sanitized) <= 0.5 ? snapshotTime : sanitized
            let previousLogical = resolvedPlaybackTime()
            let isJump = hasDiscontinuousTimeJump(from: previousLogical, to: targetTime)
            let jumpedFromSync = syncPlayerClock(
                explicitMediaTime: (force || isJump) ? targetTime : snapshotTime, forceReanchor: force || isJump)
            if force || isJump || jumpedFromSync { resynchronizePresentation(at: resolvedPlaybackTime()) }
        case .standalone:
            let didJump = syncStandaloneClock(
                currentTime: time, isPlaying: standaloneIsPlaying, playbackRate: standalonePlaybackRate,
                forceResync: force)
            if didJump, standaloneClockLayer != nil { resynchronizePresentation(at: resolvedPlaybackTime()) }
        }
        prewarmClockGate.update(mediaTime: resolvedPlaybackTime())
    }
    func setClockMode(_ mode: DanmakuTimelineClockMode) {
        guard clockMode != mode else { return }
        teardownRendering()
        clockMode = mode
        hasStandaloneTimeAnchor = false
        updateRenderingActivity()
        if window != nil {
            syncSmartMaskConfiguration()
            updateSmartMaskActivity()
        }
    }
    func setLayoutTransitioning(_ transitioning: Bool) {
        guard isTransitioning != transitioning else { return }
        isTransitioning = transitioning
        if !transitioning { relayoutActiveEntriesForGeometryChange() }
    }
    func stop() {
        DanmakuStabilityInspector.shared.unregisterRenderer(self)
        lastAppliedItemsRevision = nil
        hasStandaloneTimeAnchor = false
        cancelEmoteLoads()
        incompleteCacheKeysByURL.removeAll()
        failedEmoteCooldownByURL.removeAll()
        teardownRendering()
        maskLoader.reset()
        layerPool.removeAll(keepingCapacity: false)
    }
    /// Synchronously removes all rendered danmaku layers, cached item lists, and player clock observers on an
    /// in-place content switch while keeping the renderer registered and layer pool warm for the incoming video.
    func resetForContentSwitch() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        prewarmClockGate.advanceGeneration(mediaTime: 0)
        lastAppliedItemsRevision = nil
        hasStandaloneTimeAnchor = false
        rawSortedItems = []
        sortedItems = []
        materializedAheadIds.removeAll()
        cursor = 0
        cancelEmoteLoads()
        teardownRendering()
        currentItemObservation?.invalidate()
        currentItemObservation = nil
        playerTimeControlObservation?.invalidate()
        playerTimeControlObservation = nil
        playerRateObservation?.invalidate()
        playerRateObservation = nil
        playbackPlayer = nil
        maskLoader.reset()
        configuration = nil
        CATransaction.commit()
    }
    func attachPlaybackPlayer(_ player: AVPlayer?) {
        guard playbackPlayer !== player else { return }
        if clockMode == .avPlayer { teardownRendering() }
        currentItemObservation?.invalidate()
        currentItemObservation = nil
        playerTimeControlObservation?.invalidate()
        playerTimeControlObservation = nil
        playerRateObservation?.invalidate()
        playerRateObservation = nil
        playbackPlayer = player
        updateRenderingActivity()
        syncSmartMaskConfiguration()
        updateSmartMaskActivity()
        guard let player else { return }
        currentItemObservation = player.observe(\.currentItem, options: [.initial, .new]) {
            [weak self] observedPlayer, _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    guard let self, self.isRenderingActive, self.clockMode == .avPlayer, self.playbackPlayer === observedPlayer else { return }
                    self.installPlayerClockLayerIfNeeded(for: observedPlayer.currentItem)
                    if self.playerClockLayer != nil, self.timeObserver == nil { self.addScheduler(to: observedPlayer) }
                }
            } else {
                Task { @MainActor [weak self] in
                    guard let self, self.isRenderingActive, self.clockMode == .avPlayer, self.playbackPlayer === observedPlayer else { return }
                    self.installPlayerClockLayerIfNeeded(for: observedPlayer.currentItem)
                    if self.playerClockLayer != nil, self.timeObserver == nil { self.addScheduler(to: observedPlayer) }
                }
            }
        }
        playerTimeControlObservation = player.observe(\.timeControlStatus, options: [.new]) {
            [weak self] observedPlayer, _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    guard let self, self.playbackPlayer === observedPlayer else { return }
                    self.handlePlayerMotionStateChanged()
                }
            } else {
                Task { @MainActor [weak self] in
                    guard let self, self.playbackPlayer === observedPlayer else { return }
                    self.handlePlayerMotionStateChanged()
                }
            }
        }
        playerRateObservation = player.observe(\.rate, options: [.new]) {
            [weak self] observedPlayer, _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    guard let self, self.playbackPlayer === observedPlayer else { return }
                    self.handlePlayerMotionStateChanged()
                }
            } else {
                Task { @MainActor [weak self] in
                    guard let self, self.playbackPlayer === observedPlayer else { return }
                    self.handlePlayerMotionStateChanged()
                }
            }
        }
    }
    private var isRenderingActive: Bool {
        guard let configuration, configuration.isEnabled, configuration.hasPresentedPlayback, window != nil else {
            return false
        }
        return clockMode == .standalone || playbackPlayer != nil
    }
    private func updateRenderingActivity() {
        guard isRenderingActive else {
            teardownRendering()
            return }
        switch clockMode {
        case .avPlayer: removeStandaloneSchedulerIfNeeded()
            teardownStandaloneClockLayer()
            guard let player = playbackPlayer else {
                teardownRendering()
                return }
            installPlayerClockLayerIfNeeded(for: player.currentItem)
            syncPlayerSchedulerActivity(for: player)
            syncSmartMaskConfiguration()
        case .standalone: removeTimeObserverIfNeeded()
            teardownPlayerClockLayer()
            if let configuration, !hasStandaloneTimeAnchor {
                syncStandaloneClock(currentTime: configuration.currentTime, isPlaying: configuration.isPlaying,
                    playbackRate: configuration.playbackRate)
            }
            installStandaloneClockLayerIfNeeded()
            syncStandaloneSchedulerActivity()
        }
    }
    private func teardownRendering() {
        prewarmClockGate.advanceGeneration(mediaTime: 0)
        pacingContinuationTask?.cancel()
        pacingContinuationTask = nil
        lastPrewarmedHorizon = nil
        lastPrewarmSignature = nil
        for task in activePrewarmTasks.values { task.cancel() }
        activePrewarmTasks.removeAll()
        inFlightPrewarmKeys.removeAll()
        teardownPlayerClockLayer()
        teardownStandaloneClockLayer()
        removeTimeObserverIfNeeded()
        removeStandaloneSchedulerIfNeeded()
        detachSmartMaskLayer()
        lastObservedPlaybackTime = nil
    }
    private func installContainerLayer(on timelineLayer: CALayer, actions: [String: CAAction]) {
        timelineLayer.actions = actions
        timelineLayer.frame = bounds
        timelineLayer.masksToBounds = true
        timelineLayer.allowsGroupOpacity = false
        let container = CALayer()
        container.frame = bounds
        container.actions = actions
        container.allowsGroupOpacity = false
        if let layoutParameters { container.opacity = Float(layoutParameters.opacity) }
        timelineLayer.addSublayer(container)
        layer.addSublayer(timelineLayer)
        containerLayer = container
    }
    private func installPlayerClockLayerIfNeeded(for item: AVPlayerItem?) {
        if playerClockLayer != nil, attachedPlayerItem === item { return }
        teardownPlayerClockLayer()
        guard let item else { return }
        attachedPlayerItem = item
        let nullActions: [String: CAAction] = [
            "position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "opacity": NSNull(), "sublayers": NSNull(),
            "masksToBounds": NSNull(), "speed": NSNull(), "timeOffset": NSNull(), "beginTime": NSNull(),
        ]
        let clockLayer = CALayer()
        clockLayer.fillMode = .both
        installContainerLayer(on: clockLayer, actions: nullActions)
        playerClockLayer = clockLayer
        hasPlayerTimeAnchor = false
        _ = syncPlayerClock(forceReanchor: true)
        PlayerMetricsLog.logger.info("danmakuSync monotonic player clock installed")
        timeJumpObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemTimeJumped, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleTimeJumpNotification() }
        }
        playbackStalledObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handlePlayerMotionStateChanged() }
        }
        restartSchedulingAtPlaybackTime()
    }
    private func installStandaloneClockLayerIfNeeded() {
        guard standaloneClockLayer == nil else { return }
        let nullActions: [String: CAAction] = [
            "position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "opacity": NSNull(), "sublayers": NSNull(),
            "masksToBounds": NSNull(), "speed": NSNull(), "timeOffset": NSNull(), "beginTime": NSNull(), ]
        let clockLayer = CALayer()
        clockLayer.fillMode = .both
        installContainerLayer(on: clockLayer, actions: nullActions)
        standaloneClockLayer = clockLayer
        applyStandaloneClockLayerTiming()
        PlayerMetricsLog.logger.info("danmakuSync standalone clock installed")
        restartSchedulingAtPlaybackTime()
    }
    private func teardownStandaloneClockLayer() {
        guard standaloneClockLayer != nil else { return }
        recycleAllActiveLayers()
        for pooled in layerPool { pooled.prepareForReuse(detachFromSuperlayer: true) }
        standaloneClockLayer?.removeFromSuperlayer()
        standaloneClockLayer = nil
        if playerClockLayer == nil { containerLayer = nil }
    }
    @discardableResult private func syncStandaloneClock(
        currentTime rawTime: TimeInterval, isPlaying: Bool, playbackRate: Double, forceResync: Bool = false) -> Bool {
        guard clockMode == .standalone else { return false }
        let sanitizedTime = rawTime.isFinite ? max(0, rawTime) : 0
        let sanitizedRate = playbackRate.isFinite ? max(0.1, playbackRate) : 1
        let nowHost = CACurrentMediaTime()
        if !hasStandaloneTimeAnchor {
            standaloneAnchorLogicalTime = sanitizedTime
            standaloneAnchorHostTime = nowHost
            standaloneIsPlaying = isPlaying
            standalonePlaybackRate = sanitizedRate
            hasStandaloneTimeAnchor = true
            applyStandaloneClockLayerTiming()
            return false
        }
        let previousLogical = currentStandaloneLogicalTime(at: nowHost)
        let playingChanged = standaloneIsPlaying != isPlaying
        let rateChanged = abs(standalonePlaybackRate - sanitizedRate) > 0.001
        let delta = sanitizedTime - previousLogical
        let isDiscontinuousJump = forceResync || hasDiscontinuousTimeJump(from: previousLogical, to: sanitizedTime)
        if isDiscontinuousJump || playingChanged || rateChanged || abs(delta) > 0.35 {
            if isDiscontinuousJump {
                standaloneAnchorLogicalTime = sanitizedTime
            } else if playingChanged || rateChanged {
                standaloneAnchorLogicalTime = isPlaying && !standaloneIsPlaying
                    ? (abs(delta) <= 0.5 ? previousLogical : sanitizedTime) : previousLogical
            } else { standaloneAnchorLogicalTime = sanitizedTime }
            standaloneAnchorHostTime = nowHost
            standaloneIsPlaying = isPlaying
            standalonePlaybackRate = sanitizedRate
            applyStandaloneClockLayerTiming()
        }
        syncStandaloneSchedulerActivity()
        return isDiscontinuousJump
    }
    private func currentStandaloneLogicalTime(at hostTime: CFTimeInterval) -> Double {
        guard hasStandaloneTimeAnchor else {
            let raw = configuration?.currentTime ?? 0
            return raw.isFinite ? max(0, raw) : 0
        }
        guard standaloneIsPlaying else { return max(0, standaloneAnchorLogicalTime) }
        return max(
            0, standaloneAnchorLogicalTime + max(0, hostTime - standaloneAnchorHostTime) * standalonePlaybackRate)
    }
    private func applyStandaloneClockLayerTiming() {
        guard let clockLayer = standaloneClockLayer else { return }
        let nowHost = CACurrentMediaTime()
        let logicalNow = currentStandaloneLogicalTime(at: nowHost)
        applyMonotonicClockTiming(
            to: clockLayer, logicalNow: logicalNow, isPlaying: standaloneIsPlaying, rate: standalonePlaybackRate,
            hostNow: nowHost)
    }
    private func applyMonotonicClockTiming(
        to clockLayer: CALayer, logicalNow: Double, isPlaying: Bool, rate: Double, hostNow: CFTimeInterval
    ) {
        let clampedRate = max(0.1, rate)
        let parentNow = layer.convertTime(hostNow, from: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isPlaying {
            let shifted = logicalNow / clampedRate
            if parentNow >= shifted {
                clockLayer.beginTime = parentNow - shifted
                clockLayer.timeOffset = 0
            } else {
                clockLayer.beginTime = 0
                clockLayer.timeOffset = logicalNow - parentNow * clampedRate
            }
            clockLayer.speed = Float(clampedRate)
        } else {
            clockLayer.speed = 0
            clockLayer.beginTime = 0
            clockLayer.timeOffset = logicalNow
        }
        CATransaction.commit()
    }
    private func resolvedPlayerSnapshot() -> (mediaTime: Double, isAdvancing: Bool, rate: Double) {
        if let provider = debugPlayerClockSnapshotProvider {
            let sample = provider()
            let sanitizedTime = sample.mediaTime.isFinite ? max(0, sample.mediaTime) : 0
            let sanitizedRate = sample.rate.isFinite ? max(0.1, sample.rate) : 1
            return (sanitizedTime, sample.isAdvancing, sanitizedRate)
        }
        let mediaTime: Double = {
            if let timebase = attachedPlayerItem?.timebase {
                let sec = CMTimebaseGetTime(timebase).seconds
                if sec.isFinite { return max(0, sec) }
            }
            if let sec = playbackPlayer?.currentTime().seconds, sec.isFinite { return max(0, sec) }
            return 0
        }()
        guard let player = playbackPlayer, let item = attachedPlayerItem,
            player.timeControlStatus == .playing, player.rate > 0.001
        else {
            let configuredRate = configuration?.playbackRate ?? 1
            let fallbackRate = (configuredRate.isFinite && configuredRate > 0.05) ? configuredRate : 1
            return (mediaTime, false, fallbackRate)
        }
        if let timebase = item.timebase {
            let timebaseRate = CMTimebaseGetRate(timebase)
            if timebaseRate.isFinite, timebaseRate <= 0.001 {
                return (mediaTime, false, Double(player.rate))
            }
        }
        return (mediaTime, true, Double(player.rate))
    }
    private func currentPlayerLogicalTime(at hostTime: CFTimeInterval) -> Double {
        guard hasPlayerTimeAnchor else { return resolvedPlayerSnapshot().mediaTime }
        guard playerClockIsPlaying else { return max(0, playerAnchorLogicalTime) }
        return max(0, playerAnchorLogicalTime + max(0, hostTime - playerAnchorHostTime) * playerClockEffectiveRate)
    }
    private static func slewedClockRate(baseRate: Double, drift: Double) -> Double {
        let clampedBase = max(0.1, baseRate)
        let fraction = min(playerClockMaxSlewFraction, max(playerClockMinSlewFraction, abs(drift) * 0.08))
        let factor = drift >= 0 ? (1.0 + fraction) : (1.0 - fraction)
        return max(0.1, clampedBase * factor)
    }
    @discardableResult
    private func syncPlayerClock(explicitMediaTime: Double? = nil, forceReanchor: Bool = false) -> Bool {
        guard clockMode == .avPlayer, let clockLayer = playerClockLayer else { return false }
        let snapshot = resolvedPlayerSnapshot()
        let rawMedia = explicitMediaTime ?? snapshot.mediaTime
        let mediaTime = rawMedia.isFinite ? max(0, rawMedia) : 0
        let nowHost = CACurrentMediaTime()
        if !hasPlayerTimeAnchor {
            playerAnchorLogicalTime = mediaTime
            playerAnchorHostTime = nowHost
            playerClockIsPlaying = snapshot.isAdvancing
            playerClockRate = snapshot.rate
            playerClockEffectiveRate = snapshot.rate
            hasPlayerTimeAnchor = true
            applyMonotonicClockTiming(
                to: clockLayer, logicalNow: mediaTime, isPlaying: snapshot.isAdvancing, rate: snapshot.rate,
                hostNow: nowHost)
            return false
        }
        let previousLogical = currentPlayerLogicalTime(at: nowHost)
        let playingChanged = playerClockIsPlaying != snapshot.isAdvancing
        let rateChanged = snapshot.isAdvancing && abs(playerClockRate - snapshot.rate) > 0.001
        let drift = mediaTime - previousLogical
        let isDiscontinuousJump = hasDiscontinuousTimeJump(from: previousLogical, to: mediaTime)
        let isCurrentlySlewing = snapshot.isAdvancing && abs(playerClockEffectiveRate - snapshot.rate) > 0.0005
        let slewReachedTarget = isCurrentlySlewing && (
            (playerClockEffectiveRate > snapshot.rate && drift <= Self.playerClockSlewReleaseThreshold)
                || (playerClockEffectiveRate < snapshot.rate && drift >= -Self.playerClockSlewReleaseThreshold))
        if !forceReanchor && !isDiscontinuousJump && !playingChanged && !rateChanged {
            if snapshot.isAdvancing {
                if !isCurrentlySlewing && abs(drift) <= Self.playerClockDriftDeadband { return false }
                if isCurrentlySlewing && !slewReachedTarget {
                    let targetRate = Self.slewedClockRate(baseRate: snapshot.rate, drift: drift)
                    if abs(targetRate - playerClockEffectiveRate) < 0.004 { return false }
                }
            } else if abs(drift) <= 0.02 {
                return false
            }
        }
        let nextLogical: Double
        let nextEffectiveRate: Double
        if isDiscontinuousJump || forceReanchor || !snapshot.isAdvancing {
            nextLogical = mediaTime
            nextEffectiveRate = snapshot.rate
        } else if abs(drift) > Self.playerClockDriftDeadband
            || (isCurrentlySlewing && !slewReachedTarget && abs(drift) > Self.playerClockSlewReleaseThreshold)
        {
            nextLogical = previousLogical
            nextEffectiveRate = Self.slewedClockRate(baseRate: snapshot.rate, drift: drift)
        } else {
            nextLogical = (playingChanged || rateChanged)
                ? (abs(drift) <= 0.08 ? previousLogical : mediaTime)
                : previousLogical
            nextEffectiveRate = snapshot.rate
        }
        playerAnchorLogicalTime = nextLogical
        playerAnchorHostTime = nowHost
        playerClockIsPlaying = snapshot.isAdvancing
        playerClockRate = snapshot.rate
        playerClockEffectiveRate = nextEffectiveRate
        debugPlayerClockReanchorCount &+= 1
        applyMonotonicClockTiming(
            to: clockLayer, logicalNow: nextLogical, isPlaying: snapshot.isAdvancing, rate: nextEffectiveRate,
            hostNow: nowHost)
        updateSmartMaskActivity()
        return isDiscontinuousJump
    }
    private func handlePlayerMotionStateChanged() {
        guard isRenderingActive, clockMode == .avPlayer, playerClockLayer != nil else { return }
        if syncPlayerClock() {
            resynchronizePresentation(at: resolvedPlaybackTime())
        }
    }
    private func handleWillEnterForeground() {
        guard isRenderingActive, clockMode == .avPlayer, playerClockLayer != nil else { return }
        _ = syncPlayerClock(forceReanchor: true)
    }
    private var isPlaybackAdvancing: Bool {
        clockMode == .standalone ? standaloneIsPlaying : playerClockIsPlaying
    }
    private var needsStandaloneScheduler: Bool {
        isRenderingActive && clockMode == .standalone && standaloneClockLayer != nil && standaloneIsPlaying
            && (!sortedItems.isEmpty || !activeEntries.isEmpty)
    }
    private func syncStandaloneSchedulerActivity() {
        if needsStandaloneScheduler {
            addStandaloneSchedulerIfNeeded()
        } else {
            removeStandaloneSchedulerIfNeeded()
        }
    }
    private var needsPlayerScheduler: Bool {
        isRenderingActive && clockMode == .avPlayer && playerClockLayer != nil
            && (!sortedItems.isEmpty || !activeEntries.isEmpty || resolvedSmartMaskMode != .disabled)
    }
    private func syncPlayerSchedulerActivity(for player: AVPlayer) {
        if needsPlayerScheduler {
            if timeObserver == nil { addScheduler(to: player) }
        } else {
            removeTimeObserverIfNeeded()
        }
    }
    private func addStandaloneSchedulerIfNeeded() {
        guard standaloneSchedulerTimer == nil else { return }
        let timer = Timer(timeInterval: Self.schedulerInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.clockMode == .standalone else { return }
                self.handleSchedulerTick(at: self.resolvedPlaybackTime())
            }
        }
        timer.tolerance = Self.standaloneSchedulerTolerance
        RunLoop.main.add(timer, forMode: .common)
        standaloneSchedulerTimer = timer
    }
    private func removeStandaloneSchedulerIfNeeded() {
        standaloneSchedulerTimer?.invalidate()
        standaloneSchedulerTimer = nil
    }
    private func handleTimeJumpNotification() {
        guard isRenderingActive, playerClockLayer != nil else { return }
        let mediaNow = resolvedPlayerSnapshot().mediaTime
        let previous = lastObservedPlaybackTime ?? resolvedPlaybackTime()
        guard hasDiscontinuousTimeJump(from: previous, to: mediaNow) else {
            _ = syncPlayerClock(explicitMediaTime: mediaNow)
            return
        }
        _ = syncPlayerClock(explicitMediaTime: mediaNow, forceReanchor: true)
        resynchronizePresentation(at: mediaNow)
    }
    private func hasDiscontinuousTimeJump(from previous: Double, to current: Double) -> Bool {
        current + Self.backwardSeekResyncThreshold < previous || current - previous > Self.seekResyncThreshold
    }
    private func teardownPlayerClockLayer() {
        guard playerClockLayer != nil || attachedPlayerItem != nil || timeJumpObserver != nil
            || playbackStalledObserver != nil else { return }
        recycleAllActiveLayers()
        for pooled in layerPool { pooled.prepareForReuse(detachFromSuperlayer: true) }
        timeJumpObserver.map { NotificationCenter.default.removeObserver($0) }
        timeJumpObserver = nil
        playbackStalledObserver.map { NotificationCenter.default.removeObserver($0) }
        playbackStalledObserver = nil
        attachedPlayerItem = nil
        hasPlayerTimeAnchor = false
        playerClockIsPlaying = false
        playerClockEffectiveRate = 1
        playerClockLayer?.removeFromSuperlayer()
        playerClockLayer = nil
        if standaloneClockLayer == nil { containerLayer = nil }
    }
    private func removeTimeObserverIfNeeded() {
        if let timeObserver, let observerPlayer = timeObserverPlayer { observerPlayer.removeTimeObserver(timeObserver) }
        timeObserver = nil
        timeObserverPlayer = nil
    }
    private func addScheduler(to player: AVPlayer) {
        removeTimeObserverIfNeeded()
        timeObserverPlayer = player
        let interval = CMTime(seconds: Self.schedulerInterval, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = time.seconds.isFinite ? max(0, time.seconds) : 0
            MainActor.assumeIsolated {
                self?.handlePlayerPeriodicTick(mediaSeconds: seconds)
            }
        }
    }
    private func handlePlayerPeriodicTick(mediaSeconds: Double) {
        guard isRenderingActive, clockMode == .avPlayer, playerClockLayer != nil else { return }
        guard needsPlayerScheduler else {
            removeTimeObserverIfNeeded()
            return
        }
        if syncPlayerClock(explicitMediaTime: mediaSeconds) {
            resynchronizePresentation(at: resolvedPlaybackTime())
            return
        }
        handleSchedulerTick(at: resolvedPlaybackTime())
    }
    private func handleSchedulerTick(at now: Double) {
        guard isRenderingActive, activeTimelineLayer != nil else { return }
        if clockMode == .standalone, !standaloneIsPlaying { return }
        let workStart = DanmakuStabilityInspector.beginMainThreadWorkSample()
        defer { DanmakuStabilityInspector.endMainThreadWorkSample(workStart) }
        if let lastObservedPlaybackTime, hasDiscontinuousTimeJump(from: lastObservedPlaybackTime, to: now) {
            resynchronizePresentation(at: now)
            return }
        lastObservedPlaybackTime = now
        if activeEntries.isEmpty && cursor >= sortedItems.count { return }
        recycleExpiredLayers(at: now)
        scheduleItems(
            through: now + Self.schedulingLookAhead, currentTime: now,
            respectSpeculativeBudget: true, respectUrgentSyncBudget: true)
    }
    private func schedulePacingContinuationIfNeeded() {
        guard pacingContinuationTask == nil else { return }
        pacingContinuationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.pacingContinuationInterval)
            guard !Task.isCancelled, let self else { return }
            self.pacingContinuationTask = nil
            guard self.isRenderingActive, self.activeTimelineLayer != nil else { return }
            if self.clockMode == .standalone, !self.standaloneIsPlaying { return }
            let workStart = DanmakuStabilityInspector.beginMainThreadWorkSample()
            defer { DanmakuStabilityInspector.endMainThreadWorkSample(workStart) }
            let now = self.resolvedPlaybackTime()
            self.recycleExpiredLayers(at: now)
            self.scheduleItems(
                through: now + Self.schedulingLookAhead, currentTime: now,
                respectSpeculativeBudget: true, respectUrgentSyncBudget: true)
        }
    }
    private func restartSchedulingAtPlaybackTime() {
        guard isRenderingActive, activeTimelineLayer != nil else { return }
        lastPrewarmedHorizon = nil
        let now = resolvedPlaybackTime()
        lastObservedPlaybackTime = now
        recycleAllActiveLayers()
        materializedAheadIds.removeAll()
        positionCursor(at: now)
        scheduleItems(
            through: now + Self.schedulingLookAhead, currentTime: now,
            respectSpeculativeBudget: sortedItems.count > 32)
    }
    private func resynchronizePresentation(at explicitTime: Double? = nil) {
        guard activeTimelineLayer != nil, bounds.width > 0, bounds.height > 0 else { return }
        debugResyncCount &+= 1
        lastPrewarmedHorizon = nil
        let now = explicitTime ?? resolvedPlaybackTime()
        prewarmClockGate.update(mediaTime: now)
        materializedAheadIds.removeAll()
        lastObservedPlaybackTime = now
        recycleAllActiveLayers()
        positionCursor(at: now)
        scheduleItems(through: now + Self.schedulingLookAhead, currentTime: now)
        updateSmartMaskActivity()
    }
    private func positionCursor(at now: Double) { cursor = lowerBound(of: now - Self.schedulingLookAhead) }
    private func scheduleItems(
        through horizon: Double, currentTime: Double,
        respectSpeculativeBudget: Bool = false, respectUrgentSyncBudget: Bool = false
    ) {
        guard let configuration else { return }
        prewarmClockGate.update(mediaTime: currentTime)
        if clockMode == .standalone, bounds.width <= 0 || bounds.height <= 0 { return }
        if cursor >= sortedItems.count || sortedItems[cursor].time > horizon {
            debugLastPassBusyCount = 0
            pacingContinuationTask?.cancel()
            pacingContinuationTask = nil
            prewarmUpcomingTextCache(
                after: horizon, through: currentTime + Self.prewarmLookAhead,
                currentTime: currentTime, configuration: configuration)
            syncSmartMaskSegmentsIfNeeded(at: currentTime)
            return
        }
        var didBeginTransaction = false
        defer { if didBeginTransaction { CATransaction.commit() } }
        let parameters = layoutParameters ?? resolveLayoutParameters(for: configuration)
        let maximumActiveCount = DanmakuRenderPolicy.maximumActiveCount(
            width: viewportWidth, settings: configuration.settings, rate: configuration.playbackRate,
            loadShedding: configuration.isLoadShedding)
        let frameRateRanges = resolvedFrameRateRanges(for: configuration)
        scratchRollingStarts.removeAll(keepingCapacity: true)
        for entry in activeEntries where entry.mode == .scroll {
            Self.insertSortedStart(entry.startTime, into: &scratchRollingStarts)
        }
        let passStart = CACurrentMediaTime()
        let normalizedSettings = configuration.settings.normalized
        var firstBusyIndex: Int?
        var busyInPass = 0
        var speculativePlacementsInPass = 0
        var syncRastersInPass = 0
        var deferredUrgentPrewarmStartIndex: Int?
        var didPauseForPacing = false
        var index = cursor
        while index < sortedItems.count, sortedItems[index].time <= horizon {
            let item = sortedItems[index]
            if respectSpeculativeBudget,
                item.time > currentTime + Self.speculativeLookAheadThreshold,
                speculativePlacementsInPass >= Self.maxSpeculativePlacementsPerTick
            {
                didPauseForPacing = true
                break
            }
            let enforceSyncBudgetForItem = respectUrgentSyncBudget
                && (item.time <= currentTime + Self.speculativeLookAheadThreshold || activeEntries.count >= 12)
            if enforceSyncBudgetForItem,
                !item.isSelfSent,
                !materializedAheadIds.contains(item.id),
                !isTextCached(
                    for: item, settings: normalizedSettings,
                    usesSingleStroke: resolvedUsesSingleStroke(for: configuration))
            {
                let elapsed = CACurrentMediaTime() - passStart
                if syncRastersInPass >= Self.maximumUrgentSyncRasterizationsPerTick
                    || (syncRastersInPass > 0 && elapsed >= Self.maximumUrgentPassDuration)
                {
                    didPauseForPacing = true
                    deferredUrgentPrewarmStartIndex = index
                    if firstBusyIndex == nil { firstBusyIndex = index }
                    break
                }
            }
            let syncBefore = debugSynchronousTextRasterizationCount
            let outcome = scheduleItem(
                item, parameters: parameters, configuration: configuration,
                frameRateRanges: frameRateRanges, currentTime: currentTime,
                horizon: horizon, maximumActiveCount: maximumActiveCount,
                sortedActiveRollingStarts: &scratchRollingStarts,
                didBeginTransaction: &didBeginTransaction)
            if debugSynchronousTextRasterizationCount > syncBefore {
                syncRastersInPass += 1
            }
            if outcome == .busy {
                busyInPass += 1
                if firstBusyIndex == nil { firstBusyIndex = index }
            } else if outcome == .placed, item.time > currentTime + Self.speculativeLookAheadThreshold {
                speculativePlacementsInPass += 1
            }
            index += 1
        }
        debugLastPassBusyCount = busyInPass
        cursor = firstBusyIndex ?? min(index, sortedItems.count)
        if didPauseForPacing {
            schedulePacingContinuationIfNeeded()
        } else {
            pacingContinuationTask?.cancel()
            pacingContinuationTask = nil
        }
        if let deferredUrgentPrewarmStartIndex {
            prewarmUrgentImminentItems(
                startingAt: deferredUrgentPrewarmStartIndex, currentTime: currentTime,
                through: horizon, configuration: configuration)
        } else if busyInPass > 0 {
            prewarmUrgentImminentItems(
                startingAt: firstBusyIndex ?? cursor, currentTime: currentTime,
                through: horizon, configuration: configuration)
        }
        prewarmUpcomingTextCache(
            after: horizon, through: currentTime + Self.prewarmLookAhead,
            currentTime: currentTime, configuration: configuration, maximumActiveCount: maximumActiveCount)
        updateSmartMaskActivity()
    }
    private func scheduleItem(
        _ item: DanmakuItem, parameters: SyncLayoutParameters, configuration: DanmakuOverlayConfiguration,
        frameRateRanges: (scrolling: CAFrameRateRange, staticAnchored: CAFrameRateRange),
        currentTime: Double, horizon: Double, maximumActiveCount: Int,
        sortedActiveRollingStarts: inout [Double],
        didBeginTransaction: inout Bool
    ) -> ItemSchedulingOutcome {
        guard !materializedAheadIds.contains(item.id) else { return .skipped }
        guard item.isSelfSent || activeEntries.count < maximumActiveCount else { return .busy }
        let plannedStart = max(0, item.time)
        guard (item.isSelfSent || DanmakuRenderPolicy.supports(item, settings: configuration.settings))
                && plannedStart >= currentTime - Self.lateEntryGrace else {
            materializedAheadIds.insert(item.id)
            return .skipped
        }
        let mode: DanmakuSyncMode
        let requestedStart = max(plannedStart, currentTime)
        var effectiveStart = requestedStart
        let allowsOverlap = configuration.settings.danmakuKit.allowsDanmakuOverlap || item.isSelfSent
        let cached: DanmakuSyncCachedText
        let duration: Double
        let lane: Int?
        if item.isTopAnchored || item.isBottomAnchored {
            mode = item.isTopAnchored ? .top : .bottom
            duration = DanmakuRenderPolicy.duration(for: item, viewportWidth: viewportWidth)
            let reserved = item.isTopAnchored
                ? laneAllocator.reserveTopLane(at: effectiveStart, duration: duration, allowsOverlap: allowsOverlap)
                : laneAllocator.reserveBottomLane(at: effectiveStart, duration: duration, allowsOverlap: allowsOverlap)
            guard let reserved else { return .busy }
            lane = reserved
            cached = cachedText(for: item, configuration: configuration)
        } else {
            mode = .scroll
            if let spacedStart = rollingStartTime(
                afterSpacingFromSortedStarts: sortedActiveRollingStarts, requestedStart: requestedStart,
                horizon: horizon, latestAllowedStart: plannedStart + Self.lateEntryGrace) {
                effectiveStart = spacedStart
            } else if item.isSelfSent {
                effectiveStart = requestedStart
            } else { return .busy }
            guard laneAllocator.canReserveScrollingLane(at: effectiveStart, allowsOverlap: allowsOverlap) else {
                return .busy
            }
            cached = cachedText(for: item, configuration: configuration)
            duration = DanmakuRenderPolicy.scrollDuration(viewportWidth: viewportWidth, bitmapWidth: cached.size.width)
            let bitmapWidth = max(cached.size.width, 1)
            let reusableAt = effectiveStart + duration * Double(bitmapWidth / (max(viewportWidth, 1) + bitmapWidth))
            lane = laneAllocator.reserveScrollingLane(
                at: effectiveStart, reusableAt: reusableAt, allowsOverlap: allowsOverlap)
        }
        guard let lane else { return .busy }
        if mode == .scroll { Self.insertSortedStart(effectiveStart, into: &sortedActiveRollingStarts) }
        if !didBeginTransaction {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            didBeginTransaction = true
        }
        materialize(item, cached: cached, mode: mode, lane: lane, parameters: parameters,
            frameRateRanges: frameRateRanges, effectiveStart: effectiveStart, duration: duration)
        materializedAheadIds.insert(item.id)
        return .placed
    }
    private func materialize(_ item: DanmakuItem, cached: DanmakuSyncCachedText, mode: DanmakuSyncMode, lane: Int,
        parameters: SyncLayoutParameters,
        frameRateRanges: (scrolling: CAFrameRateRange, staticAnchored: CAFrameRateRange),
        effectiveStart: Double, duration: Double) {
        guard let containerLayer else { return }
        let bulletLayer = dequeueLayer()
        bulletLayer.configure(image: cached.image, size: cached.size, contentsScale: cached.contentsScale)
        if bulletLayer.superlayer !== containerLayer {
            containerLayer.addSublayer(bulletLayer)
        }
        debugPlacedBulletCount &+= 1
        configureAnimations(on: bulletLayer, bulletSize: cached.size, mode: mode, lane: lane, parameters: parameters,
            frameRateRanges: frameRateRanges, startTime: effectiveStart, duration: duration)
        activeEntries.append(SyncActiveEntry(
                layer: bulletLayer, mode: mode, lane: lane, size: cached.size, startTime: effectiveStart,
                endTime: effectiveStart + duration, item: item, missingEmoteURLs: cached.missingEmoteURLs))
    }
    private func rollingStartTime(
        afterSpacingFromSortedStarts existingStarts: [Double], requestedStart: Double, horizon: Double,
        latestAllowedStart: Double) -> Double? {
        var candidate = requestedStart
        let spacingTolerance = 0.000_001
        for existingStart in existingStarts {
            if candidate >= existingStart + Self.minimumRollingStartInterval - spacingTolerance { continue }
            if candidate <= existingStart - Self.minimumRollingStartInterval + spacingTolerance { break }
            candidate = existingStart + Self.minimumRollingStartInterval
        }
        return candidate <= horizon && candidate <= latestAllowedStart ? candidate : nil
    }
    private static func insertSortedStart(_ start: Double, into sortedStarts: inout [Double]) {
        if let last = sortedStarts.last, start >= last {
            sortedStarts.append(start)
            return
        }
        var low = 0
        var high = sortedStarts.count
        while low < high {
            let mid = (low + high) / 2
            if sortedStarts[mid] <= start { low = mid + 1 } else { high = mid }
        }
        sortedStarts.insert(start, at: low)
    }
    private func laneGeometry(bulletSize: CGSize, mode: DanmakuSyncMode, lane: Int, parameters: SyncLayoutParameters
    ) -> (startX: CGFloat, endX: CGFloat, y: CGFloat) {
        let frame = parameters.contentFrame
        let offset = parameters.laneHeight * (CGFloat(lane) + 0.5)
        let rawY = mode == .bottom ? frame.maxY - offset : frame.minY + offset
        let scale = max(resolvedDisplayScale, 1)
        let alignedTopY = ((rawY - bulletSize.height * 0.5) * scale).rounded() / scale
        let alignedY = alignedTopY + bulletSize.height * 0.5
        return (frame.maxX + bulletSize.width / 2, frame.minX - bulletSize.width / 2, alignedY)
    }
    private func alignedStaticCenterX(bulletWidth: CGFloat, contentFrame: CGRect) -> CGFloat {
        let scale = max(resolvedDisplayScale, 1)
        let alignedLeftX = ((contentFrame.midX - bulletWidth * 0.5) * scale).rounded() / scale
        return alignedLeftX + bulletWidth * 0.5
    }
    private func configureAnimations(
        on layer: DanmakuSyncBulletLayer, bulletSize: CGSize, mode: DanmakuSyncMode, lane: Int,
        parameters: SyncLayoutParameters,
        frameRateRanges: (scrolling: CAFrameRateRange, staticAnchored: CAFrameRateRange),
        startTime: Double, duration: Double) {
        let track = laneGeometry(bulletSize: bulletSize, mode: mode, lane: lane, parameters: parameters)
        switch mode {
        case .scroll: layer.position = CGPoint(x: track.endX, y: track.y)
            layer.opacity = 1
            let movement = CABasicAnimation(keyPath: "position.x")
            movement.fromValue = track.startX
            movement.toValue = track.endX
            configureAnimation(movement, beginTime: startTime, duration: duration,
                timingFunction: CAMediaTimingFunction(name: .linear), frameRateRange: frameRateRanges.scrolling)
            layer.add(movement, forKey: "danmaku.sync.scroll")
        case .top, .bottom:
            let staticX = alignedStaticCenterX(bulletWidth: bulletSize.width, contentFrame: parameters.contentFrame)
            layer.position = CGPoint(x: staticX, y: track.y)
            layer.opacity = 0
            let visibility = CAKeyframeAnimation(keyPath: "opacity")
            visibility.values = [0, 1, 1, 0]
            visibility.keyTimes = [0, 0.001, 0.999, 1]
            visibility.calculationMode = .linear
            configureAnimation(
                visibility, beginTime: startTime, duration: duration, timingFunction: nil,
                frameRateRange: frameRateRanges.staticAnchored)
            layer.add(visibility, forKey: "danmaku.sync.visibility")
        }
    }
    private func remapAnimations(on layer: DanmakuSyncBulletLayer, bulletSize: CGSize, mode: DanmakuSyncMode, lane: Int,
        parameters: SyncLayoutParameters,
        frameRateRanges: (scrolling: CAFrameRateRange, staticAnchored: CAFrameRateRange),
        startTime: Double, duration: Double) {
        let track = laneGeometry(bulletSize: bulletSize, mode: mode, lane: lane, parameters: parameters)
        switch mode {
        case .scroll: layer.position = CGPoint(x: track.endX, y: track.y)
            let existing = layer.animation(forKey: "danmaku.sync.scroll") as? CABasicAnimation
            let existingFrom = (existing?.fromValue as? NSNumber)?.doubleValue
            let existingTo = (existing?.toValue as? NSNumber)?.doubleValue
            let matchesTrack = existingFrom.map { abs($0 - Double(track.startX)) <= 0.5 } ?? false
                && existingTo.map { abs($0 - Double(track.endX)) <= 0.5 } ?? false
                && existing?.preferredFrameRateRange == frameRateRanges.scrolling
            if !matchesTrack {
                let movement = CABasicAnimation(keyPath: "position.x")
                movement.fromValue = track.startX
                movement.toValue = track.endX
                configureAnimation(movement, beginTime: startTime, duration: duration,
                    timingFunction: CAMediaTimingFunction(name: .linear), frameRateRange: frameRateRanges.scrolling)
                layer.add(movement, forKey: "danmaku.sync.scroll")
            }
        case .top, .bottom:
            let staticX = alignedStaticCenterX(bulletWidth: bulletSize.width, contentFrame: parameters.contentFrame)
            layer.position = CGPoint(x: staticX, y: track.y)
            let existing = layer.animation(forKey: "danmaku.sync.visibility") as? CAKeyframeAnimation
            if existing?.preferredFrameRateRange != frameRateRanges.staticAnchored {
                let visibility = CAKeyframeAnimation(keyPath: "opacity")
                visibility.values = [0, 1, 1, 0]
                visibility.keyTimes = [0, 0.001, 0.999, 1]
                visibility.calculationMode = .linear
                configureAnimation(
                    visibility, beginTime: startTime, duration: duration, timingFunction: nil,
                    frameRateRange: frameRateRanges.staticAnchored)
                layer.add(visibility, forKey: "danmaku.sync.visibility")
            }
        }
    }
    private func isEffectiveLoadShedding(for configuration: DanmakuOverlayConfiguration) -> Bool {
        configuration.isLoadShedding && configuration.playbackRate <= 1.15
    }
    private func refreshActiveAnimationFrameRateRanges(for configuration: DanmakuOverlayConfiguration) {
        guard !activeEntries.isEmpty else { return }
        let frameRateRanges = resolvedFrameRateRanges(for: configuration)
        let parameters = layoutParameters ?? resolveLayoutParameters(for: configuration)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for entry in activeEntries {
            let duration = max(0.001, entry.endTime - entry.startTime)
            remapAnimations(
                on: entry.layer, bulletSize: entry.size, mode: entry.mode, lane: entry.lane,
                parameters: parameters, frameRateRanges: frameRateRanges, startTime: entry.startTime,
                duration: duration)
        }
        CATransaction.commit()
    }
    private func resolvedFrameRateRanges(for configuration: DanmakuOverlayConfiguration)
        -> (scrolling: CAFrameRateRange, staticAnchored: CAFrameRateRange)
    {
        let environment = PlaybackEnvironment.current
        let displayMax = debugDisplayMaximumFPSOverride ?? window?.windowScene?.screen.maximumFramesPerSecond ?? 60
        let isCompactInlineViewport = viewportWidth <= 500 && bounds.height > 0 && bounds.height <= 360
        let effectiveLoadShedding = isEffectiveLoadShedding(for: configuration)
        let requestedFrameRate = configuration.settings.normalized.danmakuKit.preferredFrameRate
        let scrolling = DanmakuFrameRatePolicy.scrollingFrameRateRange(
            displayMaximum: displayMax,
            requestedFrameRate: requestedFrameRate,
            isLoadShedding: effectiveLoadShedding,
            isLowPowerMode: environment.isLowPowerModeEnabled,
            isThermallyConstrained: environment.isThermallyConstrained,
            isCompactInlineViewport: isCompactInlineViewport)
        let staticAnchored = DanmakuFrameRatePolicy.staticFrameRateRange(
            displayMaximum: displayMax,
            requestedFrameRate: requestedFrameRate,
            isLoadShedding: effectiveLoadShedding,
            isLowPowerMode: environment.isLowPowerModeEnabled,
            isThermallyConstrained: environment.isThermallyConstrained)
        return (scrolling, staticAnchored)
    }
    private func configureAnimation(
        _ animation: CAAnimation, beginTime: Double, duration: Double, timingFunction: CAMediaTimingFunction?,
        frameRateRange: CAFrameRateRange) {
        animation.beginTime = beginTime > 0 ? beginTime : AVCoreAnimationBeginTimeAtZero
        animation.duration = max(0.001, duration)
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        animation.timingFunction = timingFunction
        animation.preferredFrameRateRange = frameRateRange
    }
    private func recycleExpiredLayers(at now: Double) {
        guard !activeEntries.isEmpty else { return }
        var didBeginTransaction = false
        defer { if didBeginTransaction { CATransaction.commit() } }
        var writeIndex = 0
        for readIndex in activeEntries.indices {
            let entry = activeEntries[readIndex]
            if entry.endTime + Self.recycleGrace <= now {
                if !didBeginTransaction {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    didBeginTransaction = true
                }
                recycleLayer(entry.layer)
            } else {
                if writeIndex != readIndex { activeEntries[writeIndex] = entry }
                writeIndex += 1
            }
        }
        if writeIndex < activeEntries.count {
            activeEntries.removeSubrange(writeIndex...)
            updateSmartMaskActivity()
        }
    }
    private func recycleAllActiveLayers() {
        pacingContinuationTask?.cancel()
        pacingContinuationTask = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for entry in activeEntries { recycleLayer(entry.layer) }
        activeEntries.removeAll()
        debugLastPassBusyCount = 0
        lastRemappedParameters = nil
        laneAllocator = DanmakuSyncLaneAllocator(
            laneCount: layoutParameters?.scrollLaneCount ?? 14, staticLaneCount: layoutParameters?.staticLaneCount)
        updateSmartMaskActivity()
    }
    private func recycleLayer(_ layer: DanmakuSyncBulletLayer) {
        layer.prepareForReuse(detachFromSuperlayer: true)
        if layerPool.count < Self.maximumPooledLayers {
            layerPool.append(layer)
        }
    }
    private func dequeueLayer() -> DanmakuSyncBulletLayer { layerPool.popLast() ?? DanmakuSyncBulletLayer() }
    override func layoutSubviews() {
        super.layoutSubviews()
        UIView.performWithoutAnimation {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            activeTimelineLayer?.frame = bounds
            containerLayer?.frame = bounds
            CATransaction.commit()
            guard bounds.width > 0, bounds.height > 0,
                abs(lastLayoutSize.width - bounds.width) > 0.5 || abs(lastLayoutSize.height - bounds.height) > 0.5
            else { return }
            lastLayoutSize = bounds.size
            layoutParameters = configuration.map { resolveLayoutParameters(for: $0) }
            relayoutActiveEntriesForGeometryChange()
        }
    }
    private func rebuildAllocatorFromActiveEntries(parameters: SyncLayoutParameters) {
        var nextAllocator = DanmakuSyncLaneAllocator(
            laneCount: parameters.scrollLaneCount, staticLaneCount: parameters.staticLaneCount)
        let canvasWidth = max(viewportWidth, 1)
        for entry in activeEntries {
            let duration = max(0.001, entry.endTime - entry.startTime)
            switch entry.mode {
            case .scroll:
                let bitmapWidth = max(entry.size.width, 1)
                let reusableAt = entry.startTime + duration * Double(bitmapWidth / (canvasWidth + bitmapWidth))
                nextAllocator.markScrollingLane(entry.lane, reusableAt: reusableAt)
            case .top: nextAllocator.markTopLane(entry.lane, freeAt: entry.endTime)
            case .bottom: nextAllocator.markBottomLane(entry.lane, freeAt: entry.endTime)
            }
        }
        laneAllocator = nextAllocator
    }
    private func relayoutActiveEntriesForGeometryChange(at explicitTime: Double? = nil) {
        guard isRenderingActive, activeTimelineLayer != nil, bounds.width > 0, bounds.height > 0, let configuration
        else {
            if let parameters = layoutParameters { rebuildAllocatorIfNeeded(parameters: parameters) }
            return }
        let parameters = resolveLayoutParameters(for: configuration)
        layoutParameters = parameters
        if lastRemappedParameters == parameters { return }
        let now = explicitTime ?? resolvedPlaybackTime()
        lastObservedPlaybackTime = now
        recycleExpiredLayers(at: now)
        if activeEntries.isEmpty {
            rebuildAllocatorIfNeeded(parameters: parameters)
            lastRemappedParameters = parameters
        } else if lastRemappedParameters != parameters {
            let frameRateRanges = resolvedFrameRateRanges(for: configuration)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for index in activeEntries.indices {
                let entry = activeEntries[index]
                let duration = max(0.001, entry.endTime - entry.startTime)
                let laneCount =
                    entry.mode == .scroll ? max(1, parameters.scrollLaneCount) : max(1, parameters.staticLaneCount)
                let remappedLane = entry.lane < laneCount ? entry.lane : (entry.lane % laneCount)
                activeEntries[index].lane = remappedLane
                remapAnimations(on: entry.layer, bulletSize: entry.size, mode: entry.mode, lane: remappedLane,
                    parameters: parameters, frameRateRanges: frameRateRanges, startTime: entry.startTime,
                    duration: duration)
            }
            CATransaction.commit()
            rebuildAllocatorFromActiveEntries(parameters: parameters)
            lastRemappedParameters = parameters
        }
        positionCursor(at: now)
        scheduleItems(through: now + Self.schedulingLookAhead, currentTime: now)
        updateSmartMaskActivity()
    }
    // MARK: - Smart Person Mask (Cloud 15Hz / On-Device Vision 10Hz)
    private func syncSmartMaskConfiguration() {
        guard clockMode == .avPlayer, let configuration, configuration.isEnabled,
            configuration.hasPresentedPlayback, configuration.settings.danmakuKit.enablesSmartMask
        else {
            maskLoader.configure(maskInfo: nil)
            detachSmartMaskLayer()
            return
        }
        maskLoader.configure(maskInfo: configuration.danmakuMaskInfo)
    }
    private var resolvedSmartMaskMode: ActiveSmartMaskMode {
        guard clockMode == .avPlayer, isRenderingActive, activeTimelineLayer != nil, let configuration else {
            return .disabled
        }
        guard configuration.settings.danmakuKit.enablesSmartMask else { return .disabled }
        guard !activeEntries.isEmpty else { return .disabled }
        let environment = PlaybackEnvironment.current
        guard !environment.isThermallyConstrained, !environment.isLowPowerModeEnabled else { return .disabled }
        if configuration.danmakuMaskInfo?.normalizedURL != nil, !maskLoader.hasFailedPermanently {
            return .cloud
        }
        return .disabled
    }
    private func updateSmartMaskActivity() {
        let mode = resolvedSmartMaskMode
        let modeChanged = mode != lastAppliedMaskMode
        if modeChanged {
            lastAppliedMaskFramePTS = nil
            lastAppliedMaskMode = mode
        }
        guard mode != .disabled else {
            detachSmartMaskLayer()
            return
        }
        if clockMode == .avPlayer, let player = playbackPlayer { syncPlayerSchedulerActivity(for: player) }
        syncSmartMaskSegmentsIfNeeded()
    }
    private func refreshSmartMaskFrameIfNeeded() {
        syncSmartMaskSegmentsIfNeeded()
    }
    private func ensureSmartMaskLayers() -> (host: CALayer, shape: CAShapeLayer, bitmap: CALayer) {
        if let existingHost = maskHostLayer, let existingShape = maskShapeLayer, let existingBitmap = maskBitmapLayer {
            return (existingHost, existingShape, existingBitmap)
        }
        let nullActions: [String: CAAction] = [
            "bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "transform": NSNull(),
            "affineTransform": NSNull(), "path": NSNull(), "contents": NSNull(),
            "hidden": NSNull(), "mask": NSNull(),
        ]
        let newHost = CALayer()
        newHost.actions = nullActions
        var bars: [CALayer] = []
        for _ in 0..<4 {
            let bar = CALayer()
            bar.actions = nullActions
            bar.backgroundColor = UIColor.black.cgColor
            newHost.addSublayer(bar)
            bars.append(bar)
        }
        let newShape = CAShapeLayer()
        newShape.actions = nullActions
        newShape.anchorPoint = .zero
        newShape.fillColor = UIColor.black.cgColor
        newShape.fillRule = .evenOdd
        newHost.addSublayer(newShape)

        let newBitmap = CALayer()
        newBitmap.actions = nullActions
        newBitmap.contentsGravity = .resize
        newBitmap.minificationFilter = .linear
        newBitmap.magnificationFilter = .linear
        newHost.addSublayer(newBitmap)

        maskHostLayer = newHost
        maskOuterBars = bars
        maskShapeLayer = newShape
        maskBitmapLayer = newBitmap
        return (newHost, newShape, newBitmap)
    }
    private func updateSmartMaskGeometryLayout(
        host: CALayer, shape: CAShapeLayer, bitmap: CALayer,
        pictureRect: CGRect, vectorViewBox: CGSize?, usesBitmap: Bool
    ) {
        let maskContentsScale: CGFloat = 1
        host.contentsScale = maskContentsScale
        shape.contentsScale = maskContentsScale
        bitmap.contentsScale = maskContentsScale
        host.frame = bounds
        if maskOuterBars.count == 4 {
            maskOuterBars[0].frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, pictureRect.minY))
            maskOuterBars[1].frame = CGRect(
                x: 0, y: pictureRect.maxY, width: bounds.width, height: max(0, bounds.height - pictureRect.maxY))
            maskOuterBars[2].frame = CGRect(
                x: 0, y: pictureRect.minY, width: max(0, pictureRect.minX), height: pictureRect.height)
            maskOuterBars[3].frame = CGRect(
                x: pictureRect.maxX, y: pictureRect.minY, width: max(0, bounds.width - pictureRect.maxX),
                height: pictureRect.height)
        }
        if usesBitmap {
            if !shape.isHidden { shape.isHidden = true }
            if bitmap.isHidden { bitmap.isHidden = false }
            bitmap.frame = pictureRect
        } else if let viewBox = vectorViewBox {
            if !bitmap.isHidden { bitmap.isHidden = true }
            if shape.isHidden { shape.isHidden = false }
            let cw = max(viewBox.width, 1)
            let ch = max(viewBox.height, 1)
            shape.setAffineTransform(.identity)
            shape.bounds = CGRect(x: 0, y: 0, width: cw, height: ch)
            shape.position = pictureRect.origin
            shape.setAffineTransform(
                CGAffineTransform(scaleX: pictureRect.width / cw, y: pictureRect.height / ch))
        }
    }
    private func syncSmartMaskSegmentsIfNeeded(at explicitTime: TimeInterval? = nil) {
        let workStart = DanmakuStabilityInspector.beginMainThreadWorkSample()
        defer { DanmakuStabilityInspector.endMainThreadWorkSample(workStart) }
        guard resolvedSmartMaskMode == .cloud, let containerLayer, bounds.width > 0, bounds.height > 0 else {
            detachSmartMaskLayer()
            return
        }
        let now = explicitTime ?? resolvedPlaybackTime()
        let snapshot = maskLoader.activeLoadedSegments(around: now)
        guard !snapshot.segments.isEmpty else { return }
        if snapshot.segments.values.allSatisfy(\.isAllFullOpaque) {
            detachSmartMaskLayer()
            return
        }
        let (host, shape, bitmap) = ensureSmartMaskLayers()
        let pictureRect = configuration?.pictureFrameOverride
            ?? DanmakuVideoViewport.aspectFit(in: bounds, aspectRatio: configuration?.videoAspectRatio)
        let usesBitmap = snapshot.segments.values.first?.isBitmapSegment ?? false
        let vectorViewBox = snapshot.segments.values.compactMap(\.vectorViewBox).first
        let nextIndices = Set(snapshot.segments.keys)
        let currentAspect = configuration?.videoAspectRatio
        let currentPictureRect = configuration?.pictureFrameOverride
        let segmentsChanged = nextIndices != installedSmartMaskSegmentIndices
        let geometryChanged = lastAppliedMaskBounds != bounds
            || lastAppliedMaskAspectRatio != currentAspect
            || lastAppliedMaskPictureRect != currentPictureRect
            || activeSmartMaskVectorViewBox != vectorViewBox
            || activeSmartMaskUsesBitmap != usesBitmap
        let attachmentChanged = containerLayer.mask !== host
        guard segmentsChanged || geometryChanged || attachmentChanged else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if segmentsChanged {
            for oldIndex in installedSmartMaskSegmentIndices where snapshot.segments[oldIndex] == nil {
                let key = Self.smartMaskAnimationKey(for: oldIndex)
                shape.removeAnimation(forKey: key)
                bitmap.removeAnimation(forKey: key)
            }
            for (index, segment) in snapshot.segments where !installedSmartMaskSegmentIndices.contains(index) {
                guard let timing = DanmakuMaskKeyframePolicy.timing(
                    startSeconds: segment.startSeconds,
                    endSeconds: segment.endSeconds,
                    frameTimestamps: segment.frames.map(\.ptsSeconds))
                else { continue }
                let key = Self.smartMaskAnimationKey(for: index)
                if segment.isBitmapSegment {
                    let images: [CGImage] = segment.frames.compactMap { frame in
                        if case .bitmap(let image, _, _) = frame.content { return image }
                        return nil
                    }
                    guard images.count == segment.frames.count else { continue }
                    let anim = CAKeyframeAnimation(keyPath: "contents")
                    anim.values = images
                    anim.keyTimes = timing.keyTimes.map { NSNumber(value: $0) }
                    anim.calculationMode = .discrete
                    anim.beginTime = timing.beginTime
                    anim.duration = timing.duration
                    anim.fillMode = .removed
                    anim.isRemovedOnCompletion = false
                    bitmap.add(anim, forKey: key)
                } else {
                    let paths: [CGPath] = segment.frames.compactMap { frame in
                        if case .vector(let path, let vb, let isOpaque) = frame.content {
                            return isOpaque ? CGPath(rect: CGRect(origin: .zero, size: vb), transform: nil) : path
                        }
                        return nil
                    }
                    guard paths.count == segment.frames.count else { continue }
                    let anim = CAKeyframeAnimation(keyPath: "path")
                    anim.values = paths
                    anim.keyTimes = timing.keyTimes.map { NSNumber(value: $0) }
                    anim.calculationMode = .discrete
                    anim.beginTime = timing.beginTime
                    anim.duration = timing.duration
                    anim.fillMode = .removed
                    anim.isRemovedOnCompletion = false
                    shape.add(anim, forKey: key)
                }
            }
            installedSmartMaskSegmentIndices = nextIndices
            let fallbackFrame = snapshot.currentFrame
                ?? snapshot.segments.values.min(by: { $0.index < $1.index })?.frames.first
            if let fallbackFrame {
                switch fallbackFrame.content {
                case .vector(let path, let vb, let isOpaque):
                    shape.path = isOpaque ? CGPath(rect: CGRect(origin: .zero, size: vb), transform: nil) : path
                    lastAppliedMaskFramePTS = fallbackFrame.ptsMilliseconds
                case .bitmap(let image, _, _):
                    bitmap.contents = image
                    lastAppliedMaskFramePTS = fallbackFrame.ptsMilliseconds
                }
            }
        }
        activeSmartMaskVectorViewBox = vectorViewBox
        activeSmartMaskUsesBitmap = usesBitmap
        updateSmartMaskGeometryLayout(
            host: host, shape: shape, bitmap: bitmap,
            pictureRect: pictureRect, vectorViewBox: vectorViewBox, usesBitmap: usesBitmap)
        if containerLayer.mask !== host { containerLayer.mask = host }
        CATransaction.commit()
        lastAppliedMaskBounds = bounds
        lastAppliedMaskAspectRatio = currentAspect
        lastAppliedMaskPictureRect = currentPictureRect
    }
    private static func smartMaskAnimationKey(for segmentIndex: Int) -> String {
        "danmaku.mask.seg.\(segmentIndex)"
    }
    private func applySmartMaskFrame(_ frame: DanmakuMaskDecodedFrame) {
        guard let containerLayer, bounds.width > 0, bounds.height > 0 else { return }
        if frame.isFullOpaque {
            detachSmartMaskLayer()
            lastAppliedMaskFramePTS = frame.ptsMilliseconds
            lastAppliedMaskBounds = bounds
            lastAppliedMaskAspectRatio = configuration?.videoAspectRatio
            lastAppliedMaskPictureRect = configuration?.pictureFrameOverride
            return
        }
        let (host, shape, bitmap) = ensureSmartMaskLayers()
        let pictureRect = configuration?.pictureFrameOverride
            ?? DanmakuVideoViewport.aspectFit(in: bounds, aspectRatio: configuration?.videoAspectRatio)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for index in installedSmartMaskSegmentIndices {
            let key = Self.smartMaskAnimationKey(for: index)
            shape.removeAnimation(forKey: key)
            bitmap.removeAnimation(forKey: key)
        }
        installedSmartMaskSegmentIndices.removeAll()
        switch frame.content {
        case .vector(let path, let viewBox, _):
            activeSmartMaskVectorViewBox = viewBox
            activeSmartMaskUsesBitmap = false
            updateSmartMaskGeometryLayout(
                host: host, shape: shape, bitmap: bitmap,
                pictureRect: pictureRect, vectorViewBox: viewBox, usesBitmap: false)
            shape.path = path
        case .bitmap(let image, _, _):
            activeSmartMaskVectorViewBox = nil
            activeSmartMaskUsesBitmap = true
            updateSmartMaskGeometryLayout(
                host: host, shape: shape, bitmap: bitmap,
                pictureRect: pictureRect, vectorViewBox: nil, usesBitmap: true)
            bitmap.contents = image
        }
        if containerLayer.mask !== host { containerLayer.mask = host }
        CATransaction.commit()
        lastAppliedMaskFramePTS = frame.ptsMilliseconds
        lastAppliedMaskBounds = bounds
        lastAppliedMaskAspectRatio = configuration?.videoAspectRatio
        lastAppliedMaskPictureRect = configuration?.pictureFrameOverride
    }
    private func detachSmartMaskLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskShapeLayer?.removeAllAnimations()
        maskBitmapLayer?.removeAllAnimations()
        maskShapeLayer?.path = nil
        maskBitmapLayer?.contents = nil
        if let containerLayer, containerLayer.mask != nil {
            containerLayer.mask = nil
        }
        CATransaction.commit()
        installedSmartMaskSegmentIndices.removeAll()
        activeSmartMaskVectorViewBox = nil
        activeSmartMaskUsesBitmap = false
        lastAppliedMaskFramePTS = nil
        lastAppliedMaskBounds = .zero
        lastAppliedMaskPictureRect = nil
    }
    private func resolveLayoutParameters(for configuration: DanmakuOverlayConfiguration) -> SyncLayoutParameters {
        let settings = configuration.settings.normalized
        let overrideFrame = configuration.contentFrameOverride.map { $0.intersection(bounds) }
            .flatMap { $0.isNull || $0.height < 1 ? nil : $0 }
        let contentFrame = overrideFrame ?? DanmakuVideoViewport.insetContentFrame(
            in: bounds, aspectRatio: configuration.videoAspectRatio, topInset: configuration.topInset,
            bottomInset: configuration.bottomInset, settings: settings.danmakuKit)
        let displayAreaFraction = CGFloat(settings.danmakuKit.displayArea.fraction)
        let font = DanmakuRenderPolicy.font(
            for: DanmakuItem(id: "probe", time: 0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "0"),
            viewportWidth: max(viewportWidth, 1), scale: settings.danmakuKit.fontScale, weight: .regular)
        let laneHeight = max(CGFloat(settings.danmakuKit.trackHeight), font.lineHeight + 8)
        let scrollLaneCount = max(1, Int((contentFrame.height * displayAreaFraction) / laneHeight))
        // A short portrait band can fit only one lane. Keep the classic two-lane minimum elsewhere.
        let preferredStaticCount = max(2, scrollLaneCount / 3)
        let staticCount = overrideFrame == nil ? preferredStaticCount : min(preferredStaticCount, scrollLaneCount)
        return SyncLayoutParameters(
            laneHeight: overrideFrame == nil ? laneHeight : min(laneHeight, contentFrame.height),
            scrollLaneCount: scrollLaneCount, staticLaneCount: staticCount,
            contentFrame: contentFrame, opacity: CGFloat(min(max(settings.danmakuKit.opacity, 0.25), 1)))
    }
    private func reconcileActiveEntriesForFilterPolicyChange(
        configuration: DanmakuOverlayConfiguration, parameters: SyncLayoutParameters) {
        activeEntries = activeEntries.filter { entry in
            guard entry.item.isSelfSent || DanmakuRenderPolicy.supports(entry.item, settings: configuration.settings)
            else {
                recycleLayer(entry.layer)
                return false
            }
            return true
        }
        rebuildAllocatorFromActiveEntries(parameters: parameters)
        materializedAheadIds = Set(activeEntries.map(\.item.id))
        if isRenderingActive, activeTimelineLayer != nil {
            let now = resolvedPlaybackTime()
            positionCursor(at: now)
            scheduleItems(through: now + Self.schedulingLookAhead, currentTime: now)
        }
    }
    private func rebuildAllocatorIfNeeded(parameters: SyncLayoutParameters) {
        laneAllocator = DanmakuSyncLaneAllocator(
            laneCount: parameters.scrollLaneCount, staticLaneCount: parameters.staticLaneCount)
    }
    private func applyContainerOpacity(parameters: SyncLayoutParameters) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        containerLayer?.opacity = Float(parameters.opacity)
        CATransaction.commit()
    }
    private func resolvedPlaybackTime() -> Double {
        switch clockMode {
        case .avPlayer:
            if hasPlayerTimeAnchor && (playerClockIsPlaying || debugPlayerClockSnapshotProvider != nil) {
                return currentPlayerLogicalTime(at: CACurrentMediaTime())
            }
            return resolvedPlayerSnapshot().mediaTime
        case .standalone: return currentStandaloneLogicalTime(at: CACurrentMediaTime())
        }
    }
    private func lowerBound(of time: Double) -> Int {
        var lower = 0
        var upper = sortedItems.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if sortedItems[middle].time < time { lower = middle + 1 } else { upper = middle }
        }
        return lower
    }
    nonisolated static func cacheKey(
        for item: DanmakuItem, viewportWidth: CGFloat, settings: DanmakuSettings, scale: CGFloat = 3,
        usesSingleStroke: Bool = false
    ) -> String {
        let widthBucket = viewportWidth > 640 ? 1 : 0
        let scaleBucket = Int((max(scale, 1) * 100).rounded())
        var base = String()
        base.reserveCapacity(item.text.utf8.count + (item.inlineEmotes.isEmpty ? 52 : 100))
        base.append(item.text)
        base.append("|")
        base.append(String(item.color))
        base.append("|")
        base.append(String(Int(item.fontSize)))
        base.append("|")
        base.append(String(item.mode))
        base.append("|")
        base.append(String(widthBucket))
        base.append("|")
        base.append(String(describing: settings.danmakuKit.fontWeight))
        base.append("|")
        base.append(String(Double(settings.danmakuKit.fontScale)))
        base.append("|s")
        base.append(String(scaleBucket))
        if usesSingleStroke { base.append("|ss1") }
        if item.colorful != 0 {
            base.append("|c")
            base.append(String(item.colorful))
        }
        if item.isSelfSent { base.append("|self") }
        if item.mergedCount > 1 {
            base.append("|x")
            base.append(String(item.mergedCount))
        }
        if !item.inlineEmotes.isEmpty {
            base.append("|")
            let sorted = item.inlineEmotes.sorted { $0.key < $1.key }
            for (index, entry) in sorted.enumerated() {
                if index > 0 { base.append(",") }
                base.append(entry.key)
                base.append("=")
                base.append(entry.value.url)
            }
        }
        return base
    }
    private func referencedEmoteURLs(for item: DanmakuItem) -> [URL] {
        guard !item.inlineEmotes.isEmpty else { return [] }
        var seen = Set<URL>()
        return item.inlineEmotes.compactMap { token, emote in
            guard !token.isEmpty, item.text.contains(token), let urlString = emote.displayURL,
                let url = URL(string: urlString), seen.insert(url).inserted else { return nil }
            return url
        }
    }
    private func emoteSnapshots(for urls: [URL]) -> (snapshots: [URL: DanmakuEmoteBitmap], missingURLs: [URL]) {
        var snapshots: [URL: DanmakuEmoteBitmap] = [:]
        var missingURLs: [URL] = []
        for url in urls {
            if let image = cachedEmoteImageProvider(url), let cgImage = image.cgImage {
                snapshots[url] = DanmakuEmoteBitmap(cgImage: cgImage, scale: image.scale)
            } else { missingURLs.append(url) }
        }
        return (snapshots, missingURLs)
    }
    private func resolvedUsesSingleStroke(for configuration: DanmakuOverlayConfiguration) -> Bool {
        let env = PlaybackEnvironment.current
        return DanmakuGlyphRasterPolicy.usesSimplifiedSingleStroke(
            isPowerConstrained: env.isLowPowerModeEnabled || env.isThermallyConstrained,
            isLoadShedding: isEffectiveLoadShedding(for: configuration))
    }
    private func cachedText(for item: DanmakuItem, configuration: DanmakuOverlayConfiguration) -> DanmakuSyncCachedText
    {
        let settings = configuration.settings.normalized
        let width = max(viewportWidth, 1)
        let usesSingleStroke = resolvedUsesSingleStroke(for: configuration)
        let key = Self.cacheKey(
            for: item, viewportWidth: width, settings: settings, scale: resolvedDisplayScale,
            usesSingleStroke: usesSingleStroke)
        if let cached = textCache.object(forKey: key) {
            if cached.missingEmoteURLs.isEmpty { return cached }
            if !cached.missingEmoteURLs.contains(where: { cachedEmoteImageProvider($0) != nil }) {
                requestEmoteImages(Array(cached.missingEmoteURLs))
                return cached
            }
            textCache.removeObject(forKey: key)
        }
        let nsKey: NSString? = item.inlineEmotes.isEmpty ? (key as NSString) : nil
        if let nsKey,
            let shared = DanmakuSharedTextGlyphCache.object(forKey: nsKey)
        {
            let sharedCost = shared.image.bytesPerRow * shared.image.height
            if sharedCost <= DanmakuGlyphRasterPolicy.maxCacheableSingleGlyphBytes {
                textCache.setObject(shared, forKey: key, cost: sharedCost)
            }
            return shared
        }
        debugSynchronousTextRasterizationCount += 1
        let snapshots = emoteSnapshots(for: referencedEmoteURLs(for: item)).snapshots
        let built = Self.buildTextGlyph(item: item, viewportWidth: width, fontWeight: settings.danmakuKit.fontWeight,
            fontScale: settings.danmakuKit.fontScale, scale: resolvedDisplayScale, cachedEmotes: snapshots,
            usesSingleStroke: usesSingleStroke,
            placeholderProvider: { BiliEmoteImageStore.shared.placeholderImage(size: $0) })
        let result = built.cached
        let cost = result.image.bytesPerRow * result.image.height
        if cost <= DanmakuGlyphRasterPolicy.maxCacheableSingleGlyphBytes {
            textCache.setObject(result, forKey: key, cost: cost)
            if let nsKey {
                DanmakuSharedTextGlyphCache.setObject(result, forKey: nsKey, cost: cost)
            }
        }
        if !built.missingImageURLs.isEmpty {
            for url in built.missingImageURLs { incompleteCacheKeysByURL[url, default: []].insert(key) }
            requestEmoteImages(built.missingImageURLs)
        }
        return result
    }
    private func finishPrewarmTask(id: UUID, keys: [String]) {
        activePrewarmTasks.removeValue(forKey: id)
        for key in keys { inFlightPrewarmKeys.remove(key) }
    }
    private func isTextCached(for item: DanmakuItem, settings: DanmakuSettings, usesSingleStroke: Bool = false) -> Bool {
        let key = Self.cacheKey(
            for: item, viewportWidth: max(viewportWidth, 1), settings: settings, scale: resolvedDisplayScale,
            usesSingleStroke: usesSingleStroke)
        if textCache.object(forKey: key) != nil { return true }
        return item.inlineEmotes.isEmpty && DanmakuSharedTextGlyphCache.object(forKey: key as NSString) != nil
    }
    private func prewarmUrgentImminentItems(
        startingAt startIndex: Int, currentTime: Double, through horizon: Double,
        configuration: DanmakuOverlayConfiguration
    ) {
        let actionableFloor = lowerBound(of: max(0, currentTime - 0.35))
        var index = max(0, startIndex, actionableFloor)
        guard index < sortedItems.count else { return }
        let settings = configuration.settings.normalized
        let width = max(viewportWidth, 1)
        let scale = resolvedDisplayScale
        let usesSingleStroke = resolvedUsesSingleStroke(for: configuration)
        let nowClock = ContinuousClock.now
        var jobs: [DanmakuPrewarmRawJob] = []
        var emoteURLsToPrefetch: [URL] = []
        var seenPrefetchURLs = Set<URL>()
        var seenKeys = Set<String>()
        while index < sortedItems.count, sortedItems[index].time <= horizon,
            jobs.count < Self.maximumUrgentBackfillPrewarmCount
        {
            let item = sortedItems[index]
            index += 1
            guard !materializedAheadIds.contains(item.id),
                DanmakuRenderPolicy.supports(item, settings: settings)
            else { continue }
            let key = Self.cacheKey(
                for: item, viewportWidth: width, settings: settings, scale: scale,
                usesSingleStroke: usesSingleStroke)
            guard !inFlightPrewarmKeys.contains(key), seenKeys.insert(key).inserted else { continue }
            if textCache.object(forKey: key) != nil { continue }
            if item.inlineEmotes.isEmpty,
                let shared = DanmakuSharedTextGlyphCache.object(forKey: key as NSString)
            {
                let sharedCost = shared.image.bytesPerRow * shared.image.height
                if sharedCost <= DanmakuGlyphRasterPolicy.maxCacheableSingleGlyphBytes {
                    textCache.setObject(shared, forKey: key, cost: sharedCost)
                }
                continue
            }
            let lookup = emoteSnapshots(for: referencedEmoteURLs(for: item))
            if !lookup.missingURLs.isEmpty {
                var shouldDefer = false
                for url in lookup.missingURLs where !(failedEmoteCooldownByURL[url].map { $0 > nowClock } ?? false) {
                    shouldDefer = true
                    if seenPrefetchURLs.insert(url).inserted { emoteURLsToPrefetch.append(url) }
                }
                if shouldDefer { continue }
            }
            jobs.append(DanmakuPrewarmRawJob(
                key: key, item: item, viewportWidth: width, fontWeight: settings.danmakuKit.fontWeight,
                fontScale: settings.danmakuKit.fontScale, scale: scale,
                usesSingleStroke: usesSingleStroke, emotes: lookup.snapshots))
        }
        if !emoteURLsToPrefetch.isEmpty { requestEmoteImages(emoteURLsToPrefetch) }
        guard !jobs.isEmpty else { return }
        let queuedKeys = jobs.map(\.key)
        for key in queuedKeys { inFlightPrewarmKeys.insert(key) }
        let taskID = UUID()
        let cache = textCache
        let countLock = backgroundPrewarmCountLock
        let abortLock = prewarmAbortedExpiredCountLock
        let gate = prewarmClockGate
        let capturedGen = gate.currentGeneration()
        debugDispatchedPrewarmBatchCount &+= 1
        activePrewarmTasks[taskID] = Task.detached(priority: .userInitiated) { [weak self] in
            for job in jobs {
                if Task.isCancelled || !gate.isCurrent(capturedGen) { break }
                guard gate.shouldRasterize(generation: capturedGen, itemTime: job.item.time) else {
                    abortLock.withLock { $0 += 1 }
                    continue
                }
                if cache.object(forKey: job.key) != nil { continue }
                guard let built = Self.buildTextGlyphIfNeeded(
                    item: job.item, viewportWidth: job.viewportWidth, fontWeight: job.fontWeight,
                    fontScale: job.fontScale, scale: job.scale, cachedEmotes: job.emotes,
                    usesSingleStroke: job.usesSingleStroke,
                    shouldContinue: { !Task.isCancelled && gate.shouldRasterize(generation: capturedGen, itemTime: job.item.time) })
                else {
                    abortLock.withLock { $0 += 1 }
                    if !gate.isCurrent(capturedGen) { break }
                    continue
                }
                let cost = built.cached.image.bytesPerRow * built.cached.image.height
                countLock.withLock { $0 += 1 }
                if cost <= DanmakuGlyphRasterPolicy.maxCacheableSingleGlyphBytes {
                    cache.setObject(built.cached, forKey: job.key, cost: cost)
                    if job.item.inlineEmotes.isEmpty {
                        DanmakuSharedTextGlyphCache.setObject(built.cached, forKey: job.key as NSString, cost: cost)
                    }
                }
            }
            await MainActor.run { [weak self] in
                self?.finishPrewarmTask(id: taskID, keys: queuedKeys)
            }
        }
    }
    private func prewarmUpcomingTextCache(
        after startHorizon: Double, through endHorizon: Double, currentTime: Double? = nil,
        configuration: DanmakuOverlayConfiguration, maximumActiveCount: Int? = nil) {
        guard endHorizon > startHorizon, !sortedItems.isEmpty else { return }
        let settings = configuration.settings.normalized
        let width = max(viewportWidth, 1)
        let scale = resolvedDisplayScale
        let usesSingleStroke = resolvedUsesSingleStroke(for: configuration)
        var hasher = Hasher()
        hasher.combine(width)
        hasher.combine(scale)
        hasher.combine(settings.danmakuKit.fontWeight)
        hasher.combine(settings.danmakuKit.fontScale)
        hasher.combine(usesSingleStroke)
        let signature = hasher.finalize()
        let effectiveStart = (lastPrewarmSignature == signature ? lastPrewarmedHorizon : nil)
            .map { max(startHorizon, $0) } ?? startHorizon
        guard endHorizon > effectiveStart else { return }

        let resolvedCurrentTime = currentTime ?? startHorizon
        let resolvedMaxActive = maximumActiveCount ?? DanmakuRenderPolicy.maximumActiveCount(
            width: width, settings: settings, rate: configuration.playbackRate,
            loadShedding: configuration.isLoadShedding)
        let prewarmWindowBudget = min(
            max(resolvedMaxActive + 24, Self.maximumPrewarmWindowItemsFloor),
            Self.maximumPrewarmWindowItemsCeiling)
        var upcomingAccountedCount = 0
        var scanIndex = max(cursor, lowerBound(of: max(0, resolvedCurrentTime)))
        while scanIndex < sortedItems.count, sortedItems[scanIndex].time < effectiveStart,
            upcomingAccountedCount < prewarmWindowBudget
        {
            let upcomingItem = sortedItems[scanIndex]
            scanIndex += 1
            if DanmakuRenderPolicy.supports(upcomingItem, settings: settings) {
                upcomingAccountedCount += 1
            }
        }
        guard upcomingAccountedCount < prewarmWindowBudget else { return }

        let nowClock = ContinuousClock.now
        var index = lowerBound(of: effectiveStart)
        var jobs: [DanmakuPrewarmRawJob] = []
        var emoteURLsToPrefetch: [URL] = []
        var seenPrefetchURLs = Set<URL>()
        var seenKeys = Set<String>()
        var lastVisitedTime = effectiveStart
        var earliestDeferredTime: Double?
        var reachedWindowBudget = false
        while index < sortedItems.count, sortedItems[index].time <= endHorizon,
            jobs.count < Self.maximumPrewarmItemsPerPass
        {
            if upcomingAccountedCount >= prewarmWindowBudget {
                reachedWindowBudget = true
                break
            }
            let item = sortedItems[index]
            lastVisitedTime = item.time
            index += 1
            guard DanmakuRenderPolicy.supports(item, settings: settings) else { continue }
            upcomingAccountedCount += 1
            let key = Self.cacheKey(
                for: item, viewportWidth: width, settings: settings, scale: scale,
                usesSingleStroke: usesSingleStroke)
            if inFlightPrewarmKeys.contains(key) {
                if textCache.object(forKey: key) == nil {
                    earliestDeferredTime = min(earliestDeferredTime ?? item.time, item.time)
                }
                continue
            }
            guard seenKeys.insert(key).inserted else { continue }
            if textCache.object(forKey: key) != nil { continue }
            if item.inlineEmotes.isEmpty,
                let shared = DanmakuSharedTextGlyphCache.object(forKey: key as NSString)
            {
                let sharedCost = shared.image.bytesPerRow * shared.image.height
                if sharedCost <= DanmakuGlyphRasterPolicy.maxCacheableSingleGlyphBytes {
                    textCache.setObject(shared, forKey: key, cost: sharedCost)
                }
                continue
            }
            let lookup = emoteSnapshots(for: referencedEmoteURLs(for: item))
            if !lookup.missingURLs.isEmpty {
                var shouldDeferPlaceholderPrewarm = false
                for url in lookup.missingURLs where !(failedEmoteCooldownByURL[url].map { $0 > nowClock } ?? false) {
                    shouldDeferPlaceholderPrewarm = true
                    if seenPrefetchURLs.insert(url).inserted { emoteURLsToPrefetch.append(url) }
                }
                if shouldDeferPlaceholderPrewarm {
                    earliestDeferredTime = min(earliestDeferredTime ?? item.time, item.time)
                    continue
                }
            }
            jobs.append(DanmakuPrewarmRawJob(
                    key: key, item: item, viewportWidth: width, fontWeight: settings.danmakuKit.fontWeight,
                    fontScale: settings.danmakuKit.fontScale, scale: scale,
                    usesSingleStroke: usesSingleStroke, emotes: lookup.snapshots))
        }
        lastPrewarmSignature = signature
        let rawHorizon = (jobs.count < Self.maximumPrewarmItemsPerPass && !reachedWindowBudget)
            ? endHorizon : lastVisitedTime
        lastPrewarmedHorizon = earliestDeferredTime.map { min(rawHorizon, $0) } ?? rawHorizon
        if !emoteURLsToPrefetch.isEmpty { requestEmoteImages(emoteURLsToPrefetch) }
        guard !jobs.isEmpty else { return }
        if let firstJobTime = jobs.first?.item.time,
            firstJobTime - resolvedCurrentTime > Self.prewarmCoalesceLeadThreshold,
            jobs.count < Self.minimumCoalescedPrewarmBatchCount
        {
            lastPrewarmedHorizon = earliestDeferredTime.map { min($0, firstJobTime) } ?? firstJobTime
            return
        }
        let queuedKeys = jobs.map(\.key)
        for key in queuedKeys { inFlightPrewarmKeys.insert(key) }
        let taskID = UUID()
        let cache = textCache
        let countLock = backgroundPrewarmCountLock
        let abortLock = prewarmAbortedExpiredCountLock
        let gate = prewarmClockGate
        let capturedGen = gate.currentGeneration()
        debugDispatchedPrewarmBatchCount &+= 1
        activePrewarmTasks[taskID] = Task.detached(priority: .utility) { [weak self] in
            for job in jobs {
                if Task.isCancelled || !gate.isCurrent(capturedGen) { break }
                guard gate.shouldRasterize(generation: capturedGen, itemTime: job.item.time) else {
                    abortLock.withLock { $0 += 1 }
                    continue
                }
                if cache.object(forKey: job.key) != nil { continue }
                guard let built = Self.buildTextGlyphIfNeeded(
                    item: job.item, viewportWidth: job.viewportWidth, fontWeight: job.fontWeight,
                    fontScale: job.fontScale, scale: job.scale, cachedEmotes: job.emotes,
                    usesSingleStroke: job.usesSingleStroke,
                    shouldContinue: { !Task.isCancelled && gate.shouldRasterize(generation: capturedGen, itemTime: job.item.time) })
                else {
                    abortLock.withLock { $0 += 1 }
                    if !gate.isCurrent(capturedGen) { break }
                    continue
                }
                let cost = built.cached.image.bytesPerRow * built.cached.image.height
                countLock.withLock { $0 += 1 }
                if cost <= DanmakuGlyphRasterPolicy.maxCacheableSingleGlyphBytes {
                    cache.setObject(built.cached, forKey: job.key, cost: cost)
                    if job.item.inlineEmotes.isEmpty {
                        DanmakuSharedTextGlyphCache.setObject(built.cached, forKey: job.key as NSString, cost: cost)
                    }
                }
            }
            await MainActor.run { [weak self] in
                self?.finishPrewarmTask(id: taskID, keys: queuedKeys)
            }
        }
    }
    private func requestEmoteImages(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let now = ContinuousClock.now
        for url in urls where activeEmoteLoadTasks[url] == nil {
            if let retryAfter = failedEmoteCooldownByURL[url], retryAfter > now { continue }
            if cachedEmoteImageProvider(url) != nil { continue }
            let loader = loadEmoteImageHandler
            activeEmoteLoadTasks[url] = Task { [weak self] in
                let loaded = await loader(url)
                await MainActor.run { [weak self] in self?.handleEmoteImageLoaded(for: url, image: loaded) }
            }
        }
    }
    private func handleEmoteImageLoaded(for url: URL, image: UIImage?) {
        activeEmoteLoadTasks[url] = nil
        lastPrewarmedHorizon = nil
        let dependentKeys = incompleteCacheKeysByURL.removeValue(forKey: url) ?? []
        guard image != nil else {
            failedEmoteCooldownByURL[url] = ContinuousClock.now + Self.emoteRetryCooldown
            if isRenderingActive, let configuration {
                let now = lastObservedPlaybackTime ?? resolvedPlaybackTime()
                prewarmUpcomingTextCache(after: now, through: now + Self.prewarmLookAhead, configuration: configuration)
            }
            return }
        failedEmoteCooldownByURL.removeValue(forKey: url)
        for key in dependentKeys { textCache.removeObject(forKey: key) }
        if let configuration, !activeEntries.isEmpty {
            var didBeginTransaction = false
            for index in activeEntries.indices where activeEntries[index].missingEmoteURLs.contains(url) {
                let updated = cachedText(for: activeEntries[index].item, configuration: configuration)
                activeEntries[index].missingEmoteURLs = updated.missingEmoteURLs
                if !didBeginTransaction {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    didBeginTransaction = true
                }
                activeEntries[index].layer.configure(
                    image: updated.image, size: updated.size, contentsScale: updated.contentsScale)
            }
            if didBeginTransaction { CATransaction.commit() }
        }
        if isRenderingActive, let configuration {
            let now = lastObservedPlaybackTime ?? resolvedPlaybackTime()
            prewarmUpcomingTextCache(after: now, through: now + Self.prewarmLookAhead, configuration: configuration)
        }
    }
    private func cancelEmoteLoads() {
        for task in activeEmoteLoadTasks.values { task.cancel() }
        activeEmoteLoadTasks.removeAll()
    }
    private nonisolated static let sharedColorSpace: CGColorSpace =
        CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private nonisolated static let sharedVIPGradient: CGGradient? = {
        let gradientColors: [CGColor] = [
            UIColor(red: 1.0, green: 0.42, blue: 0.62, alpha: 1.0).cgColor,
            UIColor(red: 1.0, green: 0.60, blue: 0.38, alpha: 1.0).cgColor,
            UIColor(red: 1.0, green: 0.82, blue: 0.40, alpha: 1.0).cgColor,
        ]
        return CGGradient(colorsSpace: sharedColorSpace, colors: gradientColors as CFArray, locations: [0.0, 0.52, 1.0])
    }()
    fileprivate nonisolated static func buildTextGlyph(
        item: DanmakuItem, viewportWidth: CGFloat, fontWeight: DanmakuFontWeightOption, fontScale: Double,
        scale: CGFloat, cachedEmotes: [URL: DanmakuEmoteBitmap], usesSingleStroke: Bool = false,
        placeholderProvider: ((CGFloat) -> UIImage)? = nil
    ) -> (cached: DanmakuSyncCachedText, missingImageURLs: [URL]) {
        if let result = buildTextGlyphIfNeeded(
            item: item, viewportWidth: viewportWidth, fontWeight: fontWeight, fontScale: fontScale,
            scale: scale, cachedEmotes: cachedEmotes, usesSingleStroke: usesSingleStroke,
            placeholderProvider: placeholderProvider, shouldContinue: nil)
        {
            return result
        }
        return (DanmakuSyncCachedText(
            image: cachedFallbackClearImage, size: CGSize(width: 1, height: 1),
            contentsScale: max(scale, 1), missingEmoteURLs: []), [])
    }
    fileprivate nonisolated static func buildTextGlyphIfNeeded(
        item: DanmakuItem, viewportWidth: CGFloat, fontWeight: DanmakuFontWeightOption, fontScale: Double,
        scale: CGFloat, cachedEmotes: [URL: DanmakuEmoteBitmap], usesSingleStroke: Bool = false,
        placeholderProvider: ((CGFloat) -> UIImage)? = nil,
        shouldContinue: (@Sendable () -> Bool)? = nil
    ) -> (cached: DanmakuSyncCachedText, missingImageURLs: [URL])? {
        if let shouldContinue, !shouldContinue() { return nil }
        let resolvedWidth = max(viewportWidth, 1)
        let font = DanmakuRenderPolicy.font(
            for: item, viewportWidth: resolvedWidth, scale: fontScale, weight: fontWeight)
        let color = UIColor(
            red: CGFloat((item.color >> 16) & 0xFF) / 255, green: CGFloat((item.color >> 8) & 0xFF) / 255,
            blue: CGFloat(item.color & 0xFF) / 255, alpha: 1)
        if item.inlineEmotes.isEmpty {
            let plainHorizontalPadding: CGFloat = item.isSelfSent ? 16 : 6
            let plainVerticalPadding: CGFloat = item.isSelfSent ? 10 : 6
            guard let cgImage = rasterizePlainTextCoreText(
                text: item.text, font: font, color: color, scale: scale,
                horizontalPadding: plainHorizontalPadding, verticalPadding: plainVerticalPadding,
                isVIPGradientColorful: item.isVIPGradientColorful, isSelfSent: item.isSelfSent,
                mergedCount: item.mergedCount, usesSingleStroke: usesSingleStroke,
                shouldContinue: shouldContinue)
            else { return nil }
            return (DanmakuSyncCachedText(
                image: cgImage.image, size: cgImage.size, contentsScale: cgImage.contentsScale,
                missingEmoteURLs: []), [])
        }
        let horizontalPadding: CGFloat = item.isSelfSent ? 16 : 12
        let verticalPadding: CGFloat = item.isSelfSent ? 8 : 6
        let textShadow = NSShadow()
        textShadow.shadowColor = UIColor.black.withAlphaComponent(0.86)
        textShadow.shadowOffset = CGSize(width: 1, height: 1)
        textShadow.shadowBlurRadius = 0
        let rendered = DanmakuEmoteAttributedTextRenderer.render(
            item.text, emotes: item.inlineEmotes, font: font, color: color, shadow: textShadow,
            cachedImageForURL: { cachedEmotes[$0]?.uiImage }, placeholderImageForSize: placeholderProvider)
        if let shouldContinue, !shouldContinue() { return nil }
        let composedAttributed: NSAttributedString
        if item.mergedCount > 1 {
            let mutable = NSMutableAttributedString(attributedString: rendered.attributedText)
            let badgeFont = UIFont.monospacedDigitSystemFont(ofSize: max(11, font.pointSize * 0.76), weight: .bold)
            let badgeColor: UIColor = (item.color & 0xFF_FF_FF) == 0xFF_FF_FF && !item.isVIPGradientColorful
                ? UIColor(red: 1.0, green: 0.88, blue: 0.42, alpha: 1.0) : color
            mutable.append(NSAttributedString(
                string: " ×\(item.mergedCount)",
                attributes: [
                    .font: badgeFont, .foregroundColor: badgeColor, .shadow: textShadow,
                    .baselineOffset: font.pointSize * 0.14,
                ]))
            composedAttributed = mutable
        } else {
            composedAttributed = rendered.attributedText
        }
        let textSize = composedAttributed.boundingRect(
            with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).size
        let rawSize = CGSize(width: ceil(max(textSize.width, font.pointSize) + horizontalPadding),
            height: ceil(max(textSize.height, font.lineHeight) + verticalPadding))
        let canvas = DanmakuGlyphRasterPolicy.resolveCanvas(
            logicalWidth: rawSize.width, logicalHeight: rawSize.height, requestedScale: scale)
        if let shouldContinue, !shouldContinue() { return nil }
        let cgImage = rasterizeTextGlyph(attributedText: composedAttributed, size: canvas.logicalSize,
            scale: canvas.effectiveScale, isVIPGradientColorful: item.isVIPGradientColorful,
            isSelfSent: item.isSelfSent)
        return (DanmakuSyncCachedText(
                image: cgImage, size: canvas.logicalSize, contentsScale: canvas.effectiveScale,
                missingEmoteURLs: Set(rendered.missingImageURLs)),
            rendered.missingImageURLs)
    }
    nonisolated static func debugRasterizePlainTextForTesting(
        text: String, fontSize: CGFloat = 25, scale: CGFloat = 3, usesSingleStroke: Bool = false,
        shouldContinue: (@Sendable () -> Bool)? = nil
    ) -> (image: CGImage, size: CGSize, contentsScale: CGFloat)? {
        let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        return rasterizePlainTextCoreText(
            text: text, font: font, color: .white, scale: scale,
            horizontalPadding: 6, verticalPadding: 6,
            isVIPGradientColorful: false, isSelfSent: false,
            mergedCount: 1, usesSingleStroke: usesSingleStroke,
            shouldContinue: shouldContinue)
    }
    private nonisolated static let fgColorFromContextKey = NSAttributedString.Key(
        kCTForegroundColorFromContextAttributeName as String)
    private nonisolated static let blackHaloOuterCGColor: CGColor =
        CGColor(colorSpace: sharedColorSpace, components: [0, 0, 0, 0.32]) ?? UIColor.black.withAlphaComponent(0.32).cgColor
    private nonisolated static let blackHaloInnerCGColor: CGColor =
        CGColor(colorSpace: sharedColorSpace, components: [0, 0, 0, 0.84]) ?? UIColor.black.withAlphaComponent(0.84).cgColor
    private nonisolated static let whiteHaloOuterCGColor: CGColor =
        CGColor(colorSpace: sharedColorSpace, components: [1, 1, 1, 0.32]) ?? UIColor.white.withAlphaComponent(0.32).cgColor
    private nonisolated static let whiteHaloInnerCGColor: CGColor =
        CGColor(colorSpace: sharedColorSpace, components: [1, 1, 1, 0.84]) ?? UIColor.white.withAlphaComponent(0.84).cgColor
    private nonisolated static let selfSentBorderCGColor: CGColor =
        CGColor(colorSpace: sharedColorSpace, components: [1, 1, 1, 0.92]) ?? UIColor.white.withAlphaComponent(0.92).cgColor
    private nonisolated static let whiteFillCGColor: CGColor =
        CGColor(colorSpace: sharedColorSpace, components: [1, 1, 1, 1]) ?? UIColor.white.cgColor
    private nonisolated static let goldBadgeFillCGColor: CGColor =
        CGColor(colorSpace: sharedColorSpace, components: [1.0, 0.88, 0.42, 1.0])
        ?? UIColor(red: 1.0, green: 0.88, blue: 0.42, alpha: 1.0).cgColor
    private nonisolated static let badgeFontCache = OSAllocatedUnfairLock(initialState: [Int: UIFont]())
    private nonisolated static func cachedBadgeFont(forPointSize pointSize: CGFloat) -> UIFont {
        let resolvedSize = max(11, pointSize * 0.76)
        let bucket = Int((resolvedSize * 10).rounded())
        return badgeFontCache.withLock { cache in
            if let existing = cache[bucket] { return existing }
            let font = UIFont.monospacedDigitSystemFont(ofSize: resolvedSize, weight: .bold)
            if cache.count >= 32 { cache.removeAll(keepingCapacity: true) }
            cache[bucket] = font
            return font
        }
    }
    private nonisolated static func rasterizePlainTextCoreText(
        text: String, font: UIFont, color: UIColor, scale: CGFloat,
        horizontalPadding: CGFloat, verticalPadding: CGFloat,
        isVIPGradientColorful: Bool, isSelfSent: Bool, mergedCount: Int = 1,
        usesSingleStroke: Bool = false, shouldContinue: (@Sendable () -> Bool)? = nil
    ) -> (image: CGImage, size: CGSize, contentsScale: CGFloat)? {
        let fgKey = fgColorFromContextKey
        let attributes: [NSAttributedString.Key: Any] = [.font: font, fgKey: true]
        let attributed: NSAttributedString
        let badgeStartUTF16: Int
        if mergedCount > 1 {
            let mutable = NSMutableAttributedString(string: text, attributes: attributes)
            badgeStartUTF16 = mutable.length
            let badgeFont = cachedBadgeFont(forPointSize: font.pointSize)
            mutable.append(NSAttributedString(
                string: " ×\(mergedCount)",
                attributes: [.font: badgeFont, fgKey: true, .baselineOffset: font.pointSize * 0.14]))
            attributed = mutable
        } else {
            badgeStartUTF16 = text.utf16.count
            attributed = NSAttributedString(string: text, attributes: attributes)
        }
        let line = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        if let shouldContinue, !shouldContinue() { return nil }
        if ascent + descent <= 0 {
            ascent = font.ascender
            descent = -font.descender
        }
        let textHeight = max(ascent + descent, font.lineHeight)
        let canvas = DanmakuGlyphRasterPolicy.resolveCanvas(
            logicalWidth: max(lineWidth, font.pointSize) + horizontalPadding,
            logicalHeight: textHeight + verticalPadding,
            requestedScale: scale)
        let resolvedScale = canvas.effectiveScale
        let clampedSize = canvas.logicalSize
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let cgContext = CGContext(
            data: nil, width: canvas.pixelWidth, height: canvas.pixelHeight, bitsPerComponent: 8, bytesPerRow: 0,
            space: sharedColorSpace, bitmapInfo: bitmapInfo)
        else {
            return (cachedFallbackClearImage, clampedSize, resolvedScale)
        }
        cgContext.scaleBy(x: resolvedScale, y: resolvedScale)
        cgContext.setAllowsAntialiasing(true)
        cgContext.setShouldAntialias(true)
        cgContext.setAllowsFontSmoothing(true)
        cgContext.setShouldSmoothFonts(true)
        cgContext.setAllowsFontSubpixelPositioning(true)
        cgContext.setShouldSubpixelPositionFonts(true)
        cgContext.setAllowsFontSubpixelQuantization(true)
        cgContext.setShouldSubpixelQuantizeFonts(true)
        if isSelfSent {
            let rect = CGRect(origin: .zero, size: clampedSize).insetBy(dx: 1.5, dy: 1.5)
            let borderPath = CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil)
            cgContext.saveGState()
            cgContext.setStrokeColor(selfSentBorderCGColor)
            cgContext.setLineWidth(1.25)
            cgContext.addPath(borderPath)
            cgContext.strokePath()
            cgContext.restoreGState()
        }
        let originX = ((horizontalPadding * 0.5) * resolvedScale).rounded() / resolvedScale
        let rawBaselineY = max((clampedSize.height - (ascent + descent)) * 0.5, 0) + descent
        let baselineY = (rawBaselineY * resolvedScale).rounded() / resolvedScale
        let outerStrokeWidth = min(max(font.pointSize * 0.145, 2.4), 3.4)
        let innerStrokeWidth = min(max(font.pointSize * 0.08, 1.3), 1.8)
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1
        let usesWhiteHalo: Bool
        if isVIPGradientColorful {
            usesWhiteHalo = false
        } else {
            color.getRed(&r, green: &g, blue: &b, alpha: nil)
            let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
            usesWhiteHalo = luminance < 0.15
        }
        cgContext.saveGState()
        cgContext.setTextDrawingMode(.stroke)
        cgContext.setLineJoin(.round)
        cgContext.setLineCap(.round)
        if usesSingleStroke {
            cgContext.setLineWidth(innerStrokeWidth * 1.25)
            cgContext.setStrokeColor(usesWhiteHalo ? whiteHaloInnerCGColor : blackHaloInnerCGColor)
            cgContext.textPosition = CGPoint(x: originX, y: baselineY)
            CTLineDraw(line, cgContext)
        } else {
            cgContext.setLineWidth(outerStrokeWidth)
            cgContext.setStrokeColor(usesWhiteHalo ? whiteHaloOuterCGColor : blackHaloOuterCGColor)
            cgContext.textPosition = CGPoint(x: originX, y: baselineY)
            CTLineDraw(line, cgContext)
            cgContext.setLineWidth(innerStrokeWidth)
            cgContext.setStrokeColor(usesWhiteHalo ? whiteHaloInnerCGColor : blackHaloInnerCGColor)
            cgContext.textPosition = CGPoint(x: originX, y: baselineY)
            CTLineDraw(line, cgContext)
        }
        cgContext.restoreGState()
        if isVIPGradientColorful, let gradient = sharedVIPGradient {
            cgContext.saveGState()
            cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
            cgContext.textPosition = CGPoint(x: originX, y: baselineY)
            cgContext.setTextDrawingMode(.fill)
            cgContext.setFillColor(whiteFillCGColor)
            CTLineDraw(line, cgContext)
            cgContext.setBlendMode(.sourceAtop)
            let textRect = CGRect(x: originX, y: 0, width: max(lineWidth, 1), height: clampedSize.height)
            cgContext.drawLinearGradient(
                gradient, start: CGPoint(x: textRect.minX, y: textRect.midY),
                end: CGPoint(x: textRect.maxX, y: textRect.midY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            cgContext.endTransparencyLayer()
            cgContext.restoreGState()
        } else {
            let fillCGColor = color.cgColor
            if mergedCount > 1 {
                let isNearWhite = r > 0.92 && g > 0.92 && b > 0.92
                let badgeCGColor = isNearWhite ? goldBadgeFillCGColor : fillCGColor
                let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
                cgContext.saveGState()
                cgContext.textPosition = CGPoint(x: originX, y: baselineY)
                cgContext.setTextDrawingMode(.fill)
                for run in runs {
                    let runRange = CTRunGetStringRange(run)
                    let isBadgeRun = runRange.location >= badgeStartUTF16
                    cgContext.setFillColor(isBadgeRun ? badgeCGColor : fillCGColor)
                    CTRunDraw(run, cgContext, CFRange(location: 0, length: 0))
                }
                cgContext.restoreGState()
            } else {
                cgContext.saveGState()
                cgContext.textPosition = CGPoint(x: originX, y: baselineY)
                cgContext.setTextDrawingMode(.fill)
                cgContext.setFillColor(fillCGColor)
                CTLineDraw(line, cgContext)
                cgContext.restoreGState()
            }
        }
        return (cgContext.makeImage() ?? cachedFallbackClearImage, clampedSize, resolvedScale)
    }
    private nonisolated static let cachedFallbackClearImage: CGImage = {
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        if let ctx = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: sharedColorSpace,
            bitmapInfo: bitmapInfo), let img = ctx.makeImage()
        {
            return img
        }
        return UIGraphicsImageRenderer(size: .init(width: 1, height: 1)).image { _ in }.cgImage!
    }()
    private nonisolated static func fallbackClearImage() -> CGImage { cachedFallbackClearImage }
    private nonisolated static func rasterizeTextGlyph(
        attributedText: NSAttributedString, size clampedSize: CGSize, scale: CGFloat, isVIPGradientColorful: Bool,
        isSelfSent: Bool) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = scale
        let rect = CGRect(origin: .zero, size: clampedSize)
        let textRect = isSelfSent ? rect.insetBy(dx: 8, dy: 4) : rect
        let image = UIGraphicsImageRenderer(size: clampedSize, format: format).image { context in
            let cgContext = context.cgContext
            if isSelfSent {
                let borderPath = UIBezierPath(roundedRect: rect.insetBy(dx: 1.5, dy: 1.5), cornerRadius: 5)
                cgContext.saveGState()
                UIColor.white.withAlphaComponent(0.92).setStroke()
                borderPath.lineWidth = 1.25
                borderPath.stroke()
                cgContext.restoreGState()
            }
            attributedText.draw(in: textRect)
            guard isVIPGradientColorful, let gradient = sharedVIPGradient else { return }
            let unshadowed = NSMutableAttributedString(attributedString: attributedText)
            unshadowed.removeAttribute(.shadow, range: NSRange(location: 0, length: unshadowed.length))
            cgContext.saveGState()
            cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
            unshadowed.draw(in: textRect)
            cgContext.setBlendMode(.sourceAtop)
            cgContext.drawLinearGradient(gradient, start: CGPoint(x: textRect.minX, y: textRect.midY),
                end: CGPoint(x: textRect.maxX, y: textRect.midY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            cgContext.endTransparencyLayer()
            cgContext.restoreGState()
        }
        return image.cgImage ?? fallbackClearImage()
    }
}
