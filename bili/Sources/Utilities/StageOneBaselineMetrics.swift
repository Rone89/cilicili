import Combine
import Foundation

nonisolated struct StageOneBaselineSnapshot: Codable, Equatable, Sendable {
    let launchStartedAt: Date
    var homeFirstInteractiveMilliseconds: Int?
    var homeFirstDataMilliseconds: Int?
    var dynamicFirstDataMilliseconds: Int?
    var startupWarmupStartedMilliseconds: Int?
    var startupWarmupFinishedMilliseconds: Int?
    var networkRawChangeCount: Int
    var networkRefreshBatchCount: Int

    init(launchStartedAt: Date) {
        self.launchStartedAt = launchStartedAt
        homeFirstInteractiveMilliseconds = nil
        homeFirstDataMilliseconds = nil
        dynamicFirstDataMilliseconds = nil
        startupWarmupStartedMilliseconds = nil
        startupWarmupFinishedMilliseconds = nil
        networkRawChangeCount = 0
        networkRefreshBatchCount = 0
    }

    private enum CodingKeys: String, CodingKey {
        case launchStartedAt
        case homeFirstInteractiveMilliseconds
        case homeFirstDataMilliseconds
        case dynamicFirstDataMilliseconds
        case startupWarmupStartedMilliseconds
        case startupWarmupFinishedMilliseconds
        case deferredWarmupStartedMilliseconds
        case deferredWarmupFinishedMilliseconds
        case networkRawChangeCount
        case networkRefreshBatchCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        launchStartedAt = try container.decode(Date.self, forKey: .launchStartedAt)
        homeFirstInteractiveMilliseconds = try container.decodeIfPresent(
            Int.self,
            forKey: .homeFirstInteractiveMilliseconds
        )
        homeFirstDataMilliseconds = try container.decodeIfPresent(Int.self, forKey: .homeFirstDataMilliseconds)
        dynamicFirstDataMilliseconds = try container.decodeIfPresent(Int.self, forKey: .dynamicFirstDataMilliseconds)
        startupWarmupStartedMilliseconds = try container.decodeIfPresent(
            Int.self,
            forKey: .startupWarmupStartedMilliseconds
        ) ?? container.decodeIfPresent(Int.self, forKey: .deferredWarmupStartedMilliseconds)
        startupWarmupFinishedMilliseconds = try container.decodeIfPresent(
            Int.self,
            forKey: .startupWarmupFinishedMilliseconds
        ) ?? container.decodeIfPresent(Int.self, forKey: .deferredWarmupFinishedMilliseconds)
        networkRawChangeCount = try container.decodeIfPresent(Int.self, forKey: .networkRawChangeCount) ?? 0
        networkRefreshBatchCount = try container.decodeIfPresent(Int.self, forKey: .networkRefreshBatchCount) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(launchStartedAt, forKey: .launchStartedAt)
        try container.encodeIfPresent(homeFirstInteractiveMilliseconds, forKey: .homeFirstInteractiveMilliseconds)
        try container.encodeIfPresent(homeFirstDataMilliseconds, forKey: .homeFirstDataMilliseconds)
        try container.encodeIfPresent(dynamicFirstDataMilliseconds, forKey: .dynamicFirstDataMilliseconds)
        try container.encodeIfPresent(startupWarmupStartedMilliseconds, forKey: .startupWarmupStartedMilliseconds)
        try container.encodeIfPresent(startupWarmupFinishedMilliseconds, forKey: .startupWarmupFinishedMilliseconds)
        try container.encode(networkRawChangeCount, forKey: .networkRawChangeCount)
        try container.encode(networkRefreshBatchCount, forKey: .networkRefreshBatchCount)
    }

    mutating func markHomeFirstInteractive(elapsedMilliseconds: Int) {
        homeFirstInteractiveMilliseconds = homeFirstInteractiveMilliseconds ?? elapsedMilliseconds
    }

    mutating func markHomeFirstData(elapsedMilliseconds: Int) {
        homeFirstDataMilliseconds = homeFirstDataMilliseconds ?? elapsedMilliseconds
    }

    mutating func markDynamicFirstData(elapsedMilliseconds: Int) {
        dynamicFirstDataMilliseconds = dynamicFirstDataMilliseconds ?? elapsedMilliseconds
    }

    mutating func markStartupWarmupStarted(elapsedMilliseconds: Int) {
        startupWarmupStartedMilliseconds = startupWarmupStartedMilliseconds ?? elapsedMilliseconds
    }

    mutating func markStartupWarmupFinished(elapsedMilliseconds: Int) {
        startupWarmupFinishedMilliseconds = startupWarmupFinishedMilliseconds ?? elapsedMilliseconds
    }

    mutating func recordNetworkRawChange() {
        networkRawChangeCount += 1
    }

    mutating func recordNetworkRefreshBatch() {
        networkRefreshBatchCount += 1
    }
}

nonisolated struct StageOneBaselineHistory: Codable, Equatable, Sendable {
    static let capacity = 20

    private(set) var snapshots: [StageOneBaselineSnapshot]

    init(snapshots: [StageOneBaselineSnapshot] = []) {
        self.snapshots = Array(snapshots.suffix(Self.capacity))
    }

    mutating func upsert(_ snapshot: StageOneBaselineSnapshot) {
        if let index = snapshots.firstIndex(where: { $0.launchStartedAt == snapshot.launchStartedAt }) {
            snapshots[index] = snapshot
        } else {
            snapshots.append(snapshot)
        }
        snapshots = Array(snapshots.suffix(Self.capacity))
    }

    func networkSummary(excludingLaunchStartedAt: Date? = nil) -> StageOneNetworkSummary {
        StageOneNetworkSummary(
            snapshots: snapshots.filter {
                $0.launchStartedAt != excludingLaunchStartedAt
            }
        )
    }

    static func decode(historyData: Data?, legacyLatestData: Data?) -> Self {
        let decoder = JSONDecoder()
        if let historyData,
           let history = try? decoder.decode(Self.self, from: historyData) {
            return history
        }
        if let historyData,
           let snapshots = try? decoder.decode([StageOneBaselineSnapshot].self, from: historyData) {
            return Self(snapshots: snapshots)
        }
        if let legacyLatestData,
           let snapshot = try? decoder.decode(StageOneBaselineSnapshot.self, from: legacyLatestData) {
            return Self(snapshots: [snapshot])
        }
        return Self()
    }
}

nonisolated struct StageOneNetworkSummary: Equatable, Sendable {
    let sessionCount: Int
    let rawChangeCount: Int
    let refreshBatchCount: Int

    init(snapshots: [StageOneBaselineSnapshot]) {
        sessionCount = snapshots.count
        rawChangeCount = snapshots.reduce(0) { $0 + $1.networkRawChangeCount }
        refreshBatchCount = snapshots.reduce(0) { $0 + $1.networkRefreshBatchCount }
    }

    var averageRawChangeCount: Double {
        guard sessionCount > 0 else { return 0 }
        return Double(rawChangeCount) / Double(sessionCount)
    }

    var averageRefreshBatchCount: Double {
        guard sessionCount > 0 else { return 0 }
        return Double(refreshBatchCount) / Double(sessionCount)
    }

    var coalescingRatePercent: Int? {
        guard rawChangeCount > 0 else { return nil }
        let savedRefreshCount = max(0, rawChangeCount - refreshBatchCount)
        return Int((Double(savedRefreshCount) / Double(rawChangeCount) * 100).rounded())
    }
}

/// Serial utility-queue coalescing writer for lightweight diagnostics and
/// feedback stores. Keeps JSON encoding and atomic writes off the main actor
/// while preserving operation ordering and supporting immediate flush.
nonisolated final class CoalescedDiskPersistenceQueue: @unchecked Sendable {
    private let queue: DispatchQueue
    private let delay: TimeInterval
    private var revision: UInt64 = 0
    private var pendingWork: (@Sendable () -> Void)?

    init(label: String, delay: TimeInterval = 0.35) {
        self.queue = DispatchQueue(label: label, qos: .utility)
        self.delay = max(0, delay)
    }

    func enqueueRead<T: Sendable>(
        _ operation: @escaping @Sendable () -> T,
        completion: @escaping @Sendable (T) -> Void
    ) {
        queue.async {
            completion(operation())
        }
    }

    func scheduleWrite(_ operation: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            revision &+= 1
            let scheduledRevision = revision
            pendingWork = operation
            if delay == 0 {
                flushOnQueue()
                return
            }
            queue.asyncAfter(deadline: .now() + delay) { [self] in
                guard revision == scheduledRevision else { return }
                flushOnQueue()
            }
        }
    }

    func flush() {
        queue.async { [self] in
            flushOnQueue()
        }
    }

    func waitForPendingOperations() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                flushOnQueue()
                continuation.resume()
            }
        }
    }

    private func flushOnQueue() {
        guard let work = pendingWork else { return }
        pendingWork = nil
        work()
    }
}

/// Confined exclusively to `StageOneBaselineMetricsStore`'s serial persistence queue.
nonisolated private final class StageOneBaselineDiskHistoryBox: @unchecked Sendable {
    private var loadedHistory: StageOneBaselineHistory?

    func loadIfNeeded(historyURL: URL, legacyLatestURL: URL) -> StageOneBaselineHistory {
        if let loadedHistory {
            return loadedHistory
        }
        let decoded = StageOneBaselineHistory.decode(
            historyData: try? Data(contentsOf: historyURL),
            legacyLatestData: try? Data(contentsOf: legacyLatestURL)
        )
        loadedHistory = decoded
        return decoded
    }

    func persist(
        snapshot: StageOneBaselineSnapshot,
        legacyDirectoryURL: URL,
        historyDirectoryURL: URL,
        latestSnapshotURL: URL,
        historyURL: URL
    ) -> StageOneBaselineHistory {
        var mergedHistory = loadIfNeeded(historyURL: historyURL, legacyLatestURL: latestSnapshotURL)
        mergedHistory.upsert(snapshot)
        loadedHistory = mergedHistory
        do {
            try FileManager.default.createDirectory(
                at: legacyDirectoryURL,
                withIntermediateDirectories: true
            )
            try FileManager.default.createDirectory(
                at: historyDirectoryURL,
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(snapshot).write(to: latestSnapshotURL, options: .atomic)
            try encoder.encode(mergedHistory).write(to: historyURL, options: .atomic)
        } catch {
            // Keep merged in-memory history even if disk write fails.
        }
        return mergedHistory
    }
}

@MainActor
final class StageOneBaselineMetricsStore: ObservableObject {
    static let shared = StageOneBaselineMetricsStore()
    private static let legacyDirectoryURL = URL.cachesDirectory
        .appending(path: "StageOneBaseline", directoryHint: .isDirectory)
    private static let historyDirectoryURL = URL.applicationSupportDirectory
        .appending(path: "StageOneBaseline", directoryHint: .isDirectory)
    static let latestSnapshotURL = legacyDirectoryURL
        .appending(path: "latest.json")
    static let historyURL = historyDirectoryURL
        .appending(path: "history.json")

    @Published private(set) var snapshot: StageOneBaselineSnapshot
    @Published private(set) var history: StageOneBaselineHistory
    private var launchStartedUptime: TimeInterval
    private var hasRecordedCurrentLaunch = false
    private let persistenceQueue = CoalescedDiskPersistenceQueue(
        label: "cc.bili.stage-one-baseline-persistence",
        delay: 0.35
    )
    private let diskHistoryBox = StageOneBaselineDiskHistoryBox()

    private init() {
        launchStartedUptime = ProcessInfo.processInfo.systemUptime
        history = StageOneBaselineHistory()
        snapshot = StageOneBaselineSnapshot(launchStartedAt: Date())
        let diskBox = diskHistoryBox
        let historyURL = Self.historyURL
        let latestURL = Self.latestSnapshotURL
        persistenceQueue.enqueueRead({
            diskBox.loadIfNeeded(historyURL: historyURL, legacyLatestURL: latestURL)
        }, completion: { [weak self] loadedHistory in
            Task { @MainActor [weak self] in
                guard let self else { return }
                var merged = loadedHistory
                if self.hasRecordedCurrentLaunch {
                    merged.upsert(self.snapshot)
                } else if let last = loadedHistory.snapshots.last {
                    self.snapshot = last
                }
                self.history = merged
            }
        })
    }

    func beginLaunch() {
        launchStartedUptime = ProcessInfo.processInfo.systemUptime
        hasRecordedCurrentLaunch = true
        snapshot = StageOneBaselineSnapshot(launchStartedAt: Date())
        history.upsert(snapshot)
        schedulePersist()
    }

    func markHomeFirstInteractive() {
        guard snapshot.homeFirstInteractiveMilliseconds == nil else { return }
        hasRecordedCurrentLaunch = true
        snapshot.markHomeFirstInteractive(elapsedMilliseconds: elapsedMilliseconds())
        history.upsert(snapshot)
        schedulePersist()
    }

    func markHomeFirstData() {
        guard snapshot.homeFirstDataMilliseconds == nil else { return }
        hasRecordedCurrentLaunch = true
        snapshot.markHomeFirstData(elapsedMilliseconds: elapsedMilliseconds())
        history.upsert(snapshot)
        schedulePersist()
    }

    func markDynamicFirstData() {
        guard snapshot.dynamicFirstDataMilliseconds == nil else { return }
        hasRecordedCurrentLaunch = true
        snapshot.markDynamicFirstData(elapsedMilliseconds: elapsedMilliseconds())
        history.upsert(snapshot)
        schedulePersist()
    }

    func markStartupWarmupStarted() {
        guard snapshot.startupWarmupStartedMilliseconds == nil else { return }
        hasRecordedCurrentLaunch = true
        snapshot.markStartupWarmupStarted(elapsedMilliseconds: elapsedMilliseconds())
        history.upsert(snapshot)
        schedulePersist()
    }

    func markStartupWarmupFinished() {
        guard snapshot.startupWarmupFinishedMilliseconds == nil else { return }
        hasRecordedCurrentLaunch = true
        snapshot.markStartupWarmupFinished(elapsedMilliseconds: elapsedMilliseconds())
        history.upsert(snapshot)
        schedulePersist()
    }

    func recordNetworkRawChange() {
        hasRecordedCurrentLaunch = true
        snapshot.recordNetworkRawChange()
        history.upsert(snapshot)
        schedulePersist()
    }

    func recordNetworkRefreshBatch() {
        hasRecordedCurrentLaunch = true
        snapshot.recordNetworkRefreshBatch()
        history.upsert(snapshot)
        schedulePersist()
    }

    func flushPendingSaves() {
        persistenceQueue.flush()
    }

    private func elapsedMilliseconds() -> Int {
        max(0, Int(((ProcessInfo.processInfo.systemUptime - launchStartedUptime) * 1_000).rounded()))
    }

    private func schedulePersist() {
        let snapshotToWrite = snapshot
        let diskBox = diskHistoryBox
        let legacyDirectoryURL = Self.legacyDirectoryURL
        let historyDirectoryURL = Self.historyDirectoryURL
        let latestSnapshotURL = Self.latestSnapshotURL
        let historyURL = Self.historyURL
        persistenceQueue.scheduleWrite {
            _ = diskBox.persist(
                snapshot: snapshotToWrite,
                legacyDirectoryURL: legacyDirectoryURL,
                historyDirectoryURL: historyDirectoryURL,
                latestSnapshotURL: latestSnapshotURL,
                historyURL: historyURL
            )
        }
    }
}
