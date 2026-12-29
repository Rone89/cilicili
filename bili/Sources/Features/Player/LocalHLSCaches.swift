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

nonisolated private struct HLSTimedCache<Value: Sendable>: Sendable {
    struct Entry: Sendable {
        var value: Value
        var date: Date
    }
    let ttl: TimeInterval
    let maxCount: Int
    private(set) var entries: [String: Entry] = [:]
    mutating func value(for key: String, touch: Bool = true, onEvict: ((Value) -> Void)? = nil) -> Value? {
        trimExpired(onEvict: onEvict)
        guard var entry = entries[key] else { return nil }
        if touch {
            entry.date = Date()
            entries[key] = entry
        }
        return entry.value
    }
    mutating func removeValue(forKey key: String) -> Value? { entries.removeValue(forKey: key)?.value }
    mutating func insert(_ value: Value, for key: String, date: Date = Date(), onEvict: ((Value) -> Void)? = nil) {
        entries[key] = Entry(value: value, date: date)
        trimIfNeeded(onEvict: onEvict)
    }
    mutating func removeAll(onEvict: ((Value) -> Void)? = nil) {
        if let onEvict { entries.values.forEach { onEvict($0.value) } }
        entries.removeAll()
    }
    mutating func trimExpired(onEvict: ((Value) -> Void)? = nil) {
        let expiry = Date().addingTimeInterval(-ttl)
        for (key, entry) in entries where entry.date < expiry {
            if let removed = entries.removeValue(forKey: key) { onEvict?(removed.value) }
        }
    }
    mutating func trimIfNeeded(onEvict: ((Value) -> Void)? = nil) {
        trimExpired(onEvict: onEvict)
        guard entries.count > maxCount else { return }
        let keptKeys = Set(entries.sorted { $0.value.date > $1.value.date }.prefix(maxCount).map(\.key))
        for key in Array(entries.keys) where !keptKeys.contains(key) {
            if let removed = entries.removeValue(forKey: key) { onEvict?(removed.value) }
        }
    }
    static func keyMatches(_ key: String, mediaURLs: Set<String>) -> Bool {
        mediaURLs.contains { key.contains($0) }
    }
}

actor HLSRenditionCache {
    static let shared = HLSRenditionCache()
    enum State: String, Sendable { case hit, disk, pending, miss }
    private struct PersistedEntry: Codable, Sendable {
        let date: Date
        let rendition: HLSRendition
    }
    private struct PendingBuild {
        let id = UUID()
        let task: Task<HLSRendition, Error>
    }
    private let ttl: TimeInterval = 30 * 60
    private let maxDiskCount = 192
    private let fileManager = FileManager.default
    private let rootURL: URL
    private var memory = HLSTimedCache<HLSRendition>(ttl: 30 * 60, maxCount: 96)
    private var pendingBuilds: [String: PendingBuild] = [:]
    private var storeCountSinceDiskTrim = 0
    private var diskTrimTask: Task<Void, Never>?
    init(rootURL: URL? = nil) {
        if let rootURL {
            self.rootURL = rootURL
        } else {
            self.rootURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("HLSRenditionCache-v2", isDirectory: true)
        }
    }
    func cachedOrBuild(for key: String, builder: @escaping @Sendable () async throws -> HLSRendition) async throws -> (
        rendition: HLSRendition, state: State) {
        if let hit = memory.value(for: key) { return (hit, .hit) }
        if let persisted = loadPersistedEntry(for: key) {
            memory.insert(persisted.rendition, for: key, date: persisted.date)
            return (persisted.rendition, .disk)
        }
        if let pendingBuild = pendingBuilds[key] {
            let joinTimeout = HLSCachePendingWaiter.pendingJoinTimeoutNanoseconds()
            do {
                return (try await HLSCachePendingWaiter.value(
                        of: pendingBuild.task, timeout: joinTimeout), .pending)
            } catch HLSCachePendingWaiter.Timeout.timedOut {
                let rescueTask = Task.detached(priority: .userInitiated) { try await builder() }
                let (rendition, rescued) = try await HLSCachePendingWaiter.race(
                    existing: pendingBuild.task, rescue: rescueTask)
                if rescued {
                    if pendingBuilds[key]?.id == pendingBuild.id {
                        pendingBuilds[key] = nil
                        let now = Date()
                        memory.insert(rendition, for: key, date: now)
                        storePersistedEntry(PersistedEntry(date: now, rendition: rendition), for: key)
                    }
                    return (rendition, .miss)
                }
                return (rendition, .pending)
            } catch {
                if !Task.isCancelled, pendingBuilds[key]?.id == pendingBuild.id { pendingBuilds[key] = nil }
                throw error
            }
        }
        let pendingBuild = PendingBuild(task: Task.detached(priority: .userInitiated) { try await builder() })
        pendingBuilds[key] = pendingBuild
        do {
            let rendition = try await pendingBuild.task.value
            if pendingBuilds[key]?.id == pendingBuild.id {
                pendingBuilds[key] = nil
                let now = Date()
                memory.insert(rendition, for: key, date: now)
                storePersistedEntry(PersistedEntry(date: now, rendition: rendition), for: key)
            }
            return (rendition, .miss)
        } catch {
            if pendingBuilds[key]?.id == pendingBuild.id { pendingBuilds[key] = nil }
            throw error
        }
    }
    func clearMemoryOnly() {
        memory.removeAll()
    }
    func removeAll() {
        diskTrimTask?.cancel()
        diskTrimTask = nil
        storeCountSinceDiskTrim = 0
        pendingBuilds.values.forEach { $0.task.cancel() }
        pendingBuilds.removeAll()
        memory.removeAll()
        try? fileManager.removeItem(at: rootURL)
    }
    func removeAll(containingAny mediaURLs: Set<String>) {
        guard !mediaURLs.isEmpty else { return }
        var matchTokens = mediaURLs
        for raw in mediaURLs {
            if let url = URL(string: raw) { matchTokens.insert(VideoRangeCache.canonicalMediaIdentity(for: url)) }
        }
        let keys = Set(memory.entries.keys).union(pendingBuilds.keys).filter {
            HLSTimedCache<HLSRendition>.keyMatches($0, mediaURLs: matchTokens)
        }
        for key in keys {
            pendingBuilds.removeValue(forKey: key)?.task.cancel()
            _ = memory.removeValue(forKey: key)
            try? fileManager.removeItem(at: cacheFileURL(for: key))
        }
        guard let files = try? fileManager.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: nil) else {
            return }
        for fileURL in files {
            guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe),
                let entry = try? JSONDecoder.bili.decode(PersistedEntry.self, from: data) else { continue }
            var sourceTokens = Set(([entry.rendition.sourceURL] + entry.rendition.fallbackSourceURLs)
                .map(\.absoluteString))
            sourceTokens.insert(VideoRangeCache.canonicalMediaIdentity(for: entry.rendition.sourceURL))
            if !sourceTokens.isDisjoint(with: matchTokens) { try? fileManager.removeItem(at: fileURL) }
        }
    }
    private func loadPersistedEntry(for key: String) -> PersistedEntry? {
        let fileURL = cacheFileURL(for: key)
        guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe),
            let persisted = try? JSONDecoder.bili.decode(PersistedEntry.self, from: data) else { return nil }
        guard persisted.date >= Date().addingTimeInterval(-ttl) else {
            try? fileManager.removeItem(at: fileURL)
            return nil
        }
        return persisted
    }
    private func storePersistedEntry(_ persisted: PersistedEntry, for key: String) {
        let fileURL = cacheFileURL(for: key)
        Task.detached(priority: .utility) {
            do {
                try FileManager.default.createDirectory(
                    at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder.bili.encode(persisted).write(to: fileURL, options: .atomic)
            } catch {}
        }
        storeCountSinceDiskTrim += 1
        guard diskTrimTask == nil, storeCountSinceDiskTrim >= 16 else { return }
        let actor = self
        diskTrimTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            await actor.trimDiskAndResetCounter()
        }
    }
    private func trimDiskAndResetCounter() {
        defer {
            diskTrimTask = nil
            storeCountSinceDiskTrim = 0
        }
        guard let files = try? fileManager.contentsOfDirectory(
                at: rootURL, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let expiry = Date().addingTimeInterval(-ttl)
        let entries = files.compactMap { url -> (url: URL, date: Date)? in
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]) else { return nil }
            return (url, values.contentModificationDate ?? .distantPast)
        }
        for entry in entries where entry.date < expiry { try? fileManager.removeItem(at: entry.url) }
        let retained = entries.filter { $0.date >= expiry }
        guard retained.count > maxDiskCount else { return }
        for entry in retained.sorted(by: { $0.date < $1.date }).prefix(retained.count - maxDiskCount) {
            try? fileManager.removeItem(at: entry.url)
        }
    }
    private func cacheFileURL(for key: String) -> URL {
        rootURL.appendingPathComponent("\(Self.stableCacheHash(key)).json")
    }
    private nonisolated static func stableCacheHash(_ string: String) -> String {
        let value = string.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return String(value, radix: 16)
    }
}

nonisolated private final class PendingWaiterState<T: Sendable>: Sendable {
    private struct State: Sendable {
        var continuation: CheckedContinuation<T, Error>?
        var finishedResult: Result<T, Error>?
        var remainingFailures: Int
        var lastError: Error?
    }
    private let state: OSAllocatedUnfairLock<State>
    init(expectedFailureCount: Int = 1) {
        self.state = OSAllocatedUnfairLock(initialState: State(remainingFailures: max(expectedFailureCount, 1)))
    }
    func install(_ continuation: CheckedContinuation<T, Error>) {
        let existing: Result<T, Error>? = state.withLock { s in
            if let result = s.finishedResult { return result }
            s.continuation = continuation
            return nil
        }
        if let existing {
            continuation.resume(with: existing)
        }
    }
    @discardableResult func succeed(_ value: T) -> Bool {
        let (accepted, cont): (Bool, CheckedContinuation<T, Error>?) = state.withLock { s in
            guard s.finishedResult == nil else { return (false, nil) }
            s.finishedResult = .success(value)
            let cont = s.continuation
            s.continuation = nil
            return (true, cont)
        }
        cont?.resume(returning: value)
        return accepted
    }
    @discardableResult func fail(_ error: Error, immediate: Bool = false) -> Bool {
        let (accepted, cont, finalError): (Bool, CheckedContinuation<T, Error>?, Error?) = state.withLock { s in
            guard s.finishedResult == nil else { return (false, nil, nil) }
            s.lastError = error
            s.remainingFailures -= 1
            guard immediate || s.remainingFailures <= 0 else { return (false, nil, nil) }
            let resolved = s.lastError ?? error
            s.finishedResult = .failure(resolved)
            let cont = s.continuation
            s.continuation = nil
            return (true, cont, resolved)
        }
        if let finalError {
            cont?.resume(throwing: finalError)
        }
        return accepted
    }
}

nonisolated enum HLSCachePendingWaiter {
    enum Timeout: Error { case timedOut }
    static func pendingJoinTimeoutNanoseconds(for environment: PlaybackEnvironment = .current) -> UInt64 {
        switch environment.networkClass {
        case .wifi: return 260_000_000
        case .unknown: return 420_000_000
        case .cellular: return 700_000_000
        case .constrained: return 900_000_000
        }
    }
    /// 真正支持在 `timeout` 到期时立即脱离慢 `Task.value` 返回超时（不会像 `withThrowingTaskGroup`
    /// 那样在退出作用域时隐式死等非结构化 `task.value` 完成）。
    static func value<T: Sendable>(of task: Task<T, Error>, timeout: UInt64) async throws -> T {
        try Task.checkCancellation()
        let state = PendingWaiterState<T>(expectedFailureCount: 1)
        let timerTask = Task.detached(priority: .userInitiated) {
            do {
                try await Task.sleep(nanoseconds: timeout)
                state.fail(Timeout.timedOut, immediate: true)
            } catch {}
        }
        let watcherTask = Task.detached(priority: .userInitiated) {
            do {
                let value = try await task.value
                timerTask.cancel()
                state.succeed(value)
            } catch {
                timerTask.cancel()
                state.fail(error, immediate: true)
            }
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in state.install(continuation) }
        } onCancel: {
            timerTask.cancel()
            watcherTask.cancel()
            state.fail(CancellationError(), immediate: true)
        }
    }
    /// 当既有 `pending` 任务超过等待阈值时，并发发起高优救援任务并立刻返回最先成功者，
    /// 绝不等待慢的 `existing.value` 结束。
    static func race<T: Sendable>(existing: Task<T, Error>, rescue: Task<T, Error>) async throws -> (
        value: T, rescued: Bool) {
        try Task.checkCancellation()
        let state = PendingWaiterState<(value: T, rescued: Bool)>(expectedFailureCount: 2)
        let existingWatcher = Task.detached(priority: .userInitiated) {
            do {
                let value = try await existing.value
                if state.succeed((value: value, rescued: false)) { rescue.cancel() }
            } catch { state.fail(error, immediate: false) }
        }
        let rescueWatcher = Task.detached(priority: .userInitiated) {
            do {
                let value = try await rescue.value
                _ = state.succeed((value: value, rescued: true))
            } catch { state.fail(error, immediate: false) }
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in state.install(continuation) }
        } onCancel: {
            rescue.cancel()
            existingWatcher.cancel()
            rescueWatcher.cancel()
            state.fail(CancellationError(), immediate: true)
        }
    }
}

actor HLSBridgeRoutePlanCache {
    static let shared = HLSBridgeRoutePlanCache()
    enum State: String, Sendable { case hit, pending, miss, skippedPending }
    private struct PendingBuild {
        let id = UUID()
        let task: Task<HLSBridgeRoutePlan, Error>
    }
    private struct SyncPlanEntry: Sendable {
        let plan: HLSBridgeRoutePlan
        let expiresAt: CFTimeInterval
    }
    private static let cacheTTLSeconds: CFTimeInterval = 6 * 60
    private static let maxEntriesCount = 40
    private var memory = HLSTimedCache<HLSBridgeRoutePlan>(ttl: 6 * 60, maxCount: 40)
    private var pendingBuilds: [String: PendingBuild] = [:]
    private nonisolated let syncMirror = OSAllocatedUnfairLock<[String: SyncPlanEntry]>(initialState: [:])

    nonisolated func peek(for key: String, now: CFTimeInterval = CACurrentMediaTime()) -> HLSBridgeRoutePlan? {
        syncMirror.withLock { map in
            guard let entry = map[key], entry.expiresAt > now else { return nil }
            return entry.plan
        }
    }

    private nonisolated func recordSyncPlan(_ plan: HLSBridgeRoutePlan, for key: String) {
        let now = CACurrentMediaTime()
        let expiresAt = now + Self.cacheTTLSeconds
        syncMirror.withLock { map in
            if map.count >= Self.maxEntriesCount {
                map = map.filter { $0.value.expiresAt > now }
            }
            map[key] = SyncPlanEntry(plan: plan, expiresAt: expiresAt)
            if map.count > Self.maxEntriesCount,
                let oldestKey = map.min(by: { $0.value.expiresAt < $1.value.expiresAt })?.key
            {
                map.removeValue(forKey: oldestKey)
            }
        }
    }

    func cachedOrBuild(for key: String, builder: @escaping @Sendable () async throws -> HLSBridgeRoutePlan) async throws
        -> (plan: HLSBridgeRoutePlan, state: State) {
        if let hit = memory.value(for: key) {
            recordSyncPlan(hit, for: key)
            return (hit, .hit)
        }
        if let pendingBuild = pendingBuilds[key] {
            let joinTimeout = HLSCachePendingWaiter.pendingJoinTimeoutNanoseconds()
            do {
                let plan = try await HLSCachePendingWaiter.value(
                    of: pendingBuild.task, timeout: joinTimeout)
                if pendingBuilds[key]?.id == pendingBuild.id {
                    recordSyncPlan(plan, for: key)
                }
                return (plan, .pending)
            } catch HLSCachePendingWaiter.Timeout.timedOut {
                let rescueTask = Task.detached(priority: .userInitiated) { try await builder() }
                let (plan, rescued) = try await HLSCachePendingWaiter.race(
                    existing: pendingBuild.task, rescue: rescueTask)
                if rescued {
                    if pendingBuilds[key]?.id == pendingBuild.id {
                        pendingBuilds[key] = nil
                        memory.insert(plan, for: key)
                        recordSyncPlan(plan, for: key)
                    }
                    return (plan, .skippedPending)
                }
                if pendingBuilds[key]?.id == pendingBuild.id {
                    recordSyncPlan(plan, for: key)
                }
                return (plan, .pending)
            } catch {
                if !Task.isCancelled, pendingBuilds[key]?.id == pendingBuild.id { pendingBuilds[key] = nil }
                throw error
            }
        }
        let pendingBuild = PendingBuild(task: Task.detached(priority: .userInitiated) { try await builder() })
        pendingBuilds[key] = pendingBuild
        do {
            let plan = try await pendingBuild.task.value
            if pendingBuilds[key]?.id == pendingBuild.id {
                pendingBuilds[key] = nil
                memory.insert(plan, for: key)
                recordSyncPlan(plan, for: key)
            }
            return (plan, .miss)
        } catch {
            if pendingBuilds[key]?.id == pendingBuild.id { pendingBuilds[key] = nil }
            throw error
        }
    }
    func prebuild(
        for key: String, priority: TaskPriority = .utility,
        builder: @escaping @Sendable () async throws -> HLSBridgeRoutePlan
    ) async throws -> State {
        if let hit = memory.value(for: key) {
            recordSyncPlan(hit, for: key)
            return .hit
        }
        guard pendingBuilds[key] == nil else { return .skippedPending }
        let pendingBuild = PendingBuild(task: Task.detached(priority: priority) { try await builder() })
        pendingBuilds[key] = pendingBuild
        do {
            let plan = try await pendingBuild.task.value
            if pendingBuilds[key]?.id == pendingBuild.id {
                pendingBuilds[key] = nil
                memory.insert(plan, for: key)
                recordSyncPlan(plan, for: key)
            }
            return .miss
        } catch {
            if pendingBuilds[key]?.id == pendingBuild.id { pendingBuilds[key] = nil }
            throw error
        }
    }
    func clearMemoryOnly() {
        memory.removeAll()
        syncMirror.withLock { $0.removeAll() }
    }
    func removeAll() {
        pendingBuilds.values.forEach { $0.task.cancel() }
        pendingBuilds.removeAll()
        memory.removeAll()
        syncMirror.withLock { $0.removeAll() }
    }
    func removeAll(containingAny mediaURLs: Set<String>) {
        guard !mediaURLs.isEmpty else { return }
        var matchTokens = mediaURLs
        for raw in mediaURLs {
            if let url = URL(string: raw) { matchTokens.insert(VideoRangeCache.canonicalMediaIdentity(for: url)) }
        }
        var removedKeys: [String] = []
        for key in Set(memory.entries.keys).union(pendingBuilds.keys) {
            let matchesKey = HLSTimedCache<HLSBridgeRoutePlan>.keyMatches(key, mediaURLs: matchTokens)
            let matchesPlanSources: Bool = {
                guard let plan = memory.entries[key]?.value else { return false }
                let allURLs = plan.videoRenditions.flatMap { [$0.sourceURL] + $0.fallbackSourceURLs }
                    + [plan.audioRendition.sourceURL] + plan.audioRendition.fallbackSourceURLs
                return allURLs.contains {
                    matchTokens.contains($0.absoluteString)
                        || matchTokens.contains(VideoRangeCache.canonicalMediaIdentity(for: $0))
                }
            }()
            guard matchesKey || matchesPlanSources else { continue }
            pendingBuilds.removeValue(forKey: key)?.task.cancel()
            _ = memory.removeValue(forKey: key)
            removedKeys.append(key)
        }
        if !removedKeys.isEmpty {
            let keysToRemove = removedKeys
            syncMirror.withLock { map in
                for key in keysToRemove { map.removeValue(forKey: key) }
            }
        }
    }
}

actor LocalHLSBridgeInstanceCache {
    static let shared = LocalHLSBridgeInstanceCache()
    enum State: String, Sendable { case hit, pending, miss }
    private struct PendingBuild {
        let id = UUID()
        let storesForReuse: Bool
        let task: Task<LocalHLSBridge, Error>
    }
    private var memory = HLSTimedCache<LocalHLSBridge>(ttl: 90, maxCount: 6)
    private var pendingBuilds: [String: PendingBuild] = [:]
    func cachedOrBuild(
        for key: String, storesForReuse: Bool, builder: @escaping @Sendable () async throws -> LocalHLSBridge
    ) async throws -> (bridge: LocalHLSBridge, state: State) {
        memory.trimExpired { $0.stop() }
        if storesForReuse {
            if let hit = memory.value(for: key) { return (hit, .hit) }
        } else if let hit = memory.removeValue(forKey: key) { return (hit, .hit) }
        if let pendingBuild = pendingBuilds[key] {
            if !storesForReuse, pendingBuild.storesForReuse { pendingBuilds[key] = nil }
            do {
                let bridge = try await pendingBuild.task.value
                if pendingBuilds[key]?.id == pendingBuild.id {
                    pendingBuilds[key] = nil
                    if storesForReuse, pendingBuild.storesForReuse {
                        memory.insert(bridge, for: key) { $0.stop() }
                    }
                }
                return (bridge, .pending)
            } catch {
                if pendingBuilds[key]?.id == pendingBuild.id { pendingBuilds[key] = nil }
                throw error
            }
        }
        let pendingBuild = PendingBuild(
            storesForReuse: storesForReuse, task: Task.detached(priority: .userInitiated) { try await builder() })
        pendingBuilds[key] = pendingBuild
        do {
            let bridge = try await pendingBuild.task.value
            if pendingBuilds[key]?.id == pendingBuild.id {
                pendingBuilds[key] = nil
                if storesForReuse { memory.insert(bridge, for: key) { $0.stop() } }
            }
            return (bridge, .miss)
        } catch {
            if pendingBuilds[key]?.id == pendingBuild.id { pendingBuilds[key] = nil }
            throw error
        }
    }
    func removeAll() {
        pendingBuilds.values.forEach { $0.task.cancel() }
        pendingBuilds.removeAll()
        memory.removeAll { $0.stop() }
    }
    func removeAll(containingAny mediaURLs: Set<String>) {
        guard !mediaURLs.isEmpty else { return }
        for key in Set(memory.entries.keys).union(pendingBuilds.keys)
        where HLSTimedCache<LocalHLSBridge>.keyMatches(key, mediaURLs: mediaURLs) {
            pendingBuilds.removeValue(forKey: key)?.task.cancel()
            memory.removeValue(forKey: key)?.stop()
        }
    }
}

actor HLSSourcePreferenceCache {
    static let shared = HLSSourcePreferenceCache()
    nonisolated static let trimExpiredThrottleInterval: TimeInterval = 60
    private let ttl: TimeInterval = 24 * 60 * 60
    private let sessionAvoidanceTTL: TimeInterval = 10 * 60
    private let maxCount = 256
    private let maxHostScoreCount = 192
    private let fileManager = FileManager.default
    private let storeURL, hostScoreStoreURL: URL
    private var entries: [String: Entry] = [:]
    private var hostScores: [String: HostScore] = [:]
    private var sessionAvoidance: [String: SessionAvoidance] = [:]
    private var hasLoadedStore = false
    private var lastTrimExpiredAt: Date?
    private var trimExpiredExecutionCount = 0
    private var persistTask: Task<Void, Never>?
    private var persistDirty = false
    init(directory: URL? = nil) {
        let defaultDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let directory = directory ?? defaultDirectory
        // Old host-only observations have no reliable network attribution.
        storeURL = directory.appendingPathComponent("HLSSourcePreferenceCache-v2.json")
        hostScoreStoreURL = directory.appendingPathComponent("HLSSourceScores-v2.json")
    }
    func prewarm() {
        loadStoreIfNeeded()
    }
    var isStoreLoadedForTesting: Bool { hasLoadedStore }
    var trimExpiredExecutionCountForTesting: Int { trimExpiredExecutionCount }
    func setLastTrimExpiredAtForTesting(_ date: Date?) { lastTrimExpiredAt = date }
    func topPreferredHostOrigins(
        limit: Int = 2,
        networkClass: PlaybackEnvironment.NetworkClass = PlaybackEnvironment.current.networkClass
    ) -> [URL] {
        loadStoreIfNeeded()
        trimExpired()
        guard limit > 0 else { return [] }
        let now = Date()
        let prefix = "\(networkClass.rawValue)|"
        let rankedHosts = hostScores.compactMap { key, score -> (host: String, rankScore: Double)? in
            guard key.hasPrefix(prefix), score.successCount > 0 else { return nil }
            let host = String(key.dropFirst(prefix.count))
            guard !host.isEmpty else { return nil }
            if let avoidance = sessionAvoidance[hostScoreKey(host, networkClass: networkClass)],
                avoidance.expiresAt > now
            {
                return nil
            }
            return (host, score.rankScore)
        }.sorted { $0.rankScore < $1.rankScore }
        return rankedHosts.prefix(limit).compactMap { URL(string: "https://\($0.host)/") }
    }
    func preferredURLs(
        for urls: [URL], networkClass: PlaybackEnvironment.NetworkClass = PlaybackEnvironment.current.networkClass
    ) -> [URL] {
        loadStoreIfNeeded()
        trimExpired()
        guard urls.count > 1 else { return urls }
        let scoredURLs = urls.enumerated().map { index, url -> (index: Int, url: URL, score: Double?) in
            guard let host = url.host, let hostScore = hostScores[hostScoreKey(host, networkClass: networkClass)] else {
                return (index, url, nil)
            }
            return (index, url, hostScore.rankScore)
        }
        let urlsWithScores = scoredURLs.filter { $0.score != nil }
        if !urlsWithScores.isEmpty {
            let ordered = scoredURLs.sorted { lhs, rhs in
                let leftScore = lhs.score ?? HostScore.unmeasuredRankScore
                let rightScore = rhs.score ?? HostScore.unmeasuredRankScore
                if abs(leftScore - rightScore) > 0.01 { return leftScore < rightScore }
                if (lhs.score == nil) != (rhs.score == nil) { return lhs.index < rhs.index }
                return lhs.index < rhs.index
            }.map(\.url)
            return applyingCellularBiliTrafficCompatibility(
                to: demoteSessionAvoidedHosts(ordered, networkClass: networkClass), networkClass: networkClass)
        }
        guard let preferredURL = preferredURL(for: urls, networkClass: networkClass),
            let preferredIndex = urls.firstIndex(of: preferredURL), preferredIndex > 0 else {
            return applyingCellularBiliTrafficCompatibility(
                to: demoteSessionAvoidedHosts(urls, networkClass: networkClass), networkClass: networkClass)
        }
        var reordered = urls
        let preferred = reordered.remove(at: preferredIndex)
        reordered.insert(preferred, at: 0)
        return applyingCellularBiliTrafficCompatibility(
            to: demoteSessionAvoidedHosts(reordered, networkClass: networkClass), networkClass: networkClass)
    }
    private func applyingCellularBiliTrafficCompatibility(to urls: [URL], networkClass: PlaybackEnvironment.NetworkClass
    ) -> [URL] {
        guard CellularBiliTrafficCompatibility.currentState.isActive else { return urls }
        let availableURLs = urls.filter { !isSessionAvoided($0.host, networkClass: networkClass) }
        let avoidedURLs = urls.filter { isSessionAvoided($0.host, networkClass: networkClass) }
        return CellularBiliTrafficCompatibility.prioritizedURLsForCurrentEnvironment(availableURLs) + avoidedURLs
    }
    func recordPreferredURL(_ url: URL, for urls: [URL],
        networkClass: PlaybackEnvironment.NetworkClass = PlaybackEnvironment.current.networkClass) {
        loadStoreIfNeeded()
        guard urls.contains(url) else { return }
        let now = Date()
        entries[exactCacheKey(for: urls, networkClass: networkClass)] = Entry(
            preferredURLString: url.absoluteString, date: now)
        if let hostKey = hostCacheKey(for: urls, networkClass: networkClass) {
            entries[hostKey] = Entry(preferredURLString: url.absoluteString, date: now)
        }
        trimExpired()
        trimIfNeeded()
        persistDirty = true
        schedulePersist()
    }
    func recordResult(url: URL, for urls: [URL], elapsedMilliseconds: Double, bytes: Int64, succeeded: Bool,
        failureReason: String? = nil, failurePenaltyMultiplier: Int = 1, metricsID: String? = nil, title: String? = nil,
        networkClass: PlaybackEnvironment.NetworkClass = PlaybackEnvironment.current.networkClass) {
        loadStoreIfNeeded()
        guard urls.contains(url), let host = url.host else { return }
        let now = Date()
        var score = hostScores[hostScoreKey(host, networkClass: networkClass)] ?? HostScore()
        score.record(elapsedMilliseconds: elapsedMilliseconds, bytes: bytes, succeeded: succeeded, date: now)
        PlaybackURLPreferenceStore.shared.record(
            url: url, elapsedMilliseconds: elapsedMilliseconds, bytes: bytes, succeeded: succeeded,
            networkClass: networkClass)
        hostScores[hostScoreKey(host, networkClass: networkClass)] = score
        if succeeded {
            clearSessionAvoidance(for: host, networkClass: networkClass)
            entries[exactCacheKey(for: urls, networkClass: networkClass)] = Entry(
                preferredURLString: url.absoluteString, date: now)
            if let hostKey = hostCacheKey(for: urls, networkClass: networkClass) {
                entries[hostKey] = Entry(preferredURLString: url.absoluteString, date: now)
            }
        } else {
            markSessionAvoidedHost(
                host, reason: failureReason ?? "range-failed", penaltyMultiplier: max(failurePenaltyMultiplier, 1),
                metricsID: metricsID, title: title, networkClass: networkClass)
        }
        trimExpired()
        trimIfNeeded()
        trimHostScoresIfNeeded()
        persistDirty = true
        schedulePersist()
    }
    func recordFailure(url: URL, for urls: [URL], elapsedMilliseconds: Double, error: Error, metricsID: String? = nil,
        title: String? = nil, networkClass: PlaybackEnvironment.NetworkClass = PlaybackEnvironment.current.networkClass
    ) {
        guard HLSBridgeRemoteFailure.shouldRecordSourceFailure(error) else { return }
        recordResult(url: url, for: urls, elapsedMilliseconds: elapsedMilliseconds, bytes: 0, succeeded: false,
            failureReason: HLSBridgeRemoteFailure.sourceAvoidanceReason(for: error),
            failurePenaltyMultiplier: HLSBridgeRemoteFailure.sourceAvoidancePenaltyMultiplier(for: error),
            metricsID: metricsID, title: title, networkClass: networkClass)
    }
    func recordSessionAvoidance(host: String?, reason: String, metricsID: String?, title: String? = nil,
        networkClass: PlaybackEnvironment.NetworkClass = PlaybackEnvironment.current.networkClass) {
        loadStoreIfNeeded()
        guard let host else { return }
        markSessionAvoidedHost(
            host, reason: reason, penaltyMultiplier: 2, metricsID: metricsID, title: title, networkClass: networkClass)
    }
    func diagnostics(
        for urls: [URL], networkClass: PlaybackEnvironment.NetworkClass = PlaybackEnvironment.current.networkClass
    ) -> [HLSBridgeSourceDiagnosticsSnapshot] {
        loadStoreIfNeeded()
        trimExpired()
        let orderedURLs = preferredURLs(for: urls.removingDuplicates(), networkClass: networkClass)
        let now = Date()
        var seenHosts = Set<String>()
        return orderedURLs.enumerated().compactMap { index, url -> HLSBridgeSourceDiagnosticsSnapshot? in
            guard let host = normalizedHost(url.host), seenHosts.insert(host).inserted else { return nil }
            let score = hostScores[hostScoreKey(host, networkClass: networkClass)]
            let avoidance = sessionAvoidance[hostScoreKey(host, networkClass: networkClass)]
            let isAvoided = avoidance.map { $0.expiresAt > now } ?? false
            return HLSBridgeSourceDiagnosticsSnapshot(
                host: host, order: index + 1, averageMilliseconds: score.map { Int($0.averageMilliseconds.rounded()) },
                averageKilobytesPerSecond: Int((score?.averageKilobytesPerSecond ?? 0).rounded()),
                successCount: score?.successCount ?? 0, failureCount: score?.failureCount ?? 0,
                isSessionAvoided: isAvoided, avoidanceReason: isAvoided ? avoidance?.reason : nil,
                avoidanceExpiresAt: isAvoided ? avoidance?.expiresAt : nil)
        }
    }
    private func preferredURL(for urls: [URL], networkClass: PlaybackEnvironment.NetworkClass) -> URL? {
        let keys = [
            exactCacheKey(for: urls, networkClass: networkClass), hostCacheKey(for: urls, networkClass: networkClass),
        ].compactMap { $0 }
        for key in keys {
            guard let entry = entries[key], let url = URL(string: entry.preferredURLString) else { continue }
            if urls.contains(url) { return url }
            if let host = url.host, let matchingURL = urls.first(where: { $0.host == host }) { return matchingURL }
        }
        return nil
    }
    private func exactCacheKey(for urls: [URL], networkClass: PlaybackEnvironment.NetworkClass) -> String {
        "\(networkClass.performanceSampleKey)|exact|" + urls.map(\.absoluteString).joined(separator: "|")
    }
    private func hostCacheKey(for urls: [URL], networkClass: PlaybackEnvironment.NetworkClass) -> String? {
        let hosts = urls.compactMap(\.host)
        guard hosts.count > 1 else { return nil }
        return "\(networkClass.performanceSampleKey)|host|" + hosts.joined(separator: "|")
    }
    private func demoteSessionAvoidedHosts(_ urls: [URL], networkClass: PlaybackEnvironment.NetworkClass) -> [URL] {
        guard !sessionAvoidance.isEmpty else { return urls }
        var preferred: [URL] = []
        var avoided: [URL] = []
        for url in urls {
            if isSessionAvoided(url.host, networkClass: networkClass) {
                avoided.append(url)
            } else { preferred.append(url) }
        }
        guard !preferred.isEmpty else { return urls }
        return preferred + avoided
    }
    private func markSessionAvoidedHost(
        _ host: String, reason: String, penaltyMultiplier: Int, metricsID: String?, title: String?,
        networkClass: PlaybackEnvironment.NetworkClass) {
        guard let host = normalizedHost(host) else { return }
        let key = hostScoreKey(host, networkClass: networkClass)
        trimSessionAvoidance()
        let existing = sessionAvoidance[key]
        let failureCount = min((existing?.failureCount ?? 0) + max(penaltyMultiplier, 1), 8)
        let penaltySeconds = min(sessionAvoidanceTTL, 90 + TimeInterval(failureCount) * 75)
        let expiresAt = Date().addingTimeInterval(penaltySeconds)
        sessionAvoidance[key] = SessionAvoidance(reason: reason, failureCount: failureCount, expiresAt: expiresAt)
        PlayerMetricsLog.logger.info(
            "hlsSourceSessionAvoid host=\(host, privacy: .public) network=\(networkClass.performanceSampleKey, privacy: .public) reason=\(reason, privacy: .public) failures=\(failureCount, privacy: .public) ttl=\(Int(penaltySeconds), privacy: .public)s"
        )
        if let metricsID {
            Task { @MainActor in
                PlayerMetricsLog.record(.network, metricsID: metricsID, title: title, message:
                        "sessionAvoid host=\(host) network=\(networkClass.performanceSampleKey) reason=\(reason) failures=\(failureCount) ttl=\(Int(penaltySeconds))s"
                )
            }
        }
    }
    private func clearSessionAvoidance(for host: String, networkClass: PlaybackEnvironment.NetworkClass) {
        guard let host = normalizedHost(host) else { return }
        let key = hostScoreKey(host, networkClass: networkClass)
        sessionAvoidance[key] = nil
    }
    private func isSessionAvoided(_ host: String?, networkClass: PlaybackEnvironment.NetworkClass) -> Bool {
        guard let host = normalizedHost(host) else { return false }
        let key = hostScoreKey(host, networkClass: networkClass)
        guard let avoidance = sessionAvoidance[key] else { return false }
        return avoidance.expiresAt > Date()
    }
    private func hostScoreKey(_ host: String, networkClass: PlaybackEnvironment.NetworkClass) -> String {
        "\(networkClass.performanceSampleKey)|\(host.lowercased())"
    }
    private func normalizedHost(_ host: String?) -> String? {
        let trimmed = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
    private func trimSessionAvoidance(now: Date = Date()) {
        guard !sessionAvoidance.isEmpty else { return }
        sessionAvoidance = sessionAvoidance.filter { $0.value.expiresAt > now }
    }
    private func trimExpired(force: Bool = false, now: Date = Date()) {
        if !force, let lastTrimExpiredAt,
            now.timeIntervalSince(lastTrimExpiredAt) < Self.trimExpiredThrottleInterval
        {
            return
        }
        lastTrimExpiredAt = now
        trimExpiredExecutionCount += 1
        let expiry = now.addingTimeInterval(-ttl)
        if !entries.isEmpty {
            entries = entries.filter { $0.value.date >= expiry }
        }
        if !hostScores.isEmpty {
            hostScores = hostScores.filter { $0.value.date >= expiry }
        }
        trimSessionAvoidance(now: now)
    }
    private func trimIfNeeded() {
        guard entries.count > maxCount else { return }
        let keptKeys = Set(entries.sorted { $0.value.date > $1.value.date }.prefix(maxCount).map(\.key))
        entries = entries.filter { keptKeys.contains($0.key) }
    }
    private func trimHostScoresIfNeeded() {
        guard hostScores.count > maxHostScoreCount else { return }
        let keptKeys = Set(hostScores.sorted { $0.value.date > $1.value.date }.prefix(maxHostScoreCount).map(\.key))
        hostScores = hostScores.filter { keptKeys.contains($0.key) }
    }
    private func loadStoreIfNeeded() {
        guard !hasLoadedStore else { return }
        hasLoadedStore = true
        if let data = try? Data(contentsOf: storeURL),
            let persisted = try? JSONDecoder.bili.decode([String: Entry].self, from: data)
        { entries = persisted }
        if let data = try? Data(contentsOf: hostScoreStoreURL),
            let persistedScores = try? JSONDecoder.bili.decode([String: HostScore].self, from: data)
        { hostScores = persistedScores }
        trimExpired(force: true)
        trimIfNeeded()
        trimHostScoresIfNeeded()
    }
    nonisolated static let persistDebounceNanoseconds: UInt64 = 8_000_000_000
    private func schedulePersist() {
        guard persistTask == nil else { return }
        let actor = self
        let storeURL = storeURL
        let hostScoreStoreURL = hostScoreStoreURL
        let debounce = Self.persistDebounceNanoseconds
        persistTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: debounce)
            guard !Task.isCancelled else { return }
            let entries = await actor.persistenceSnapshotForWrite()
            Self.writePersistedEntries(
                entries.entries, hostScores: entries.hostScores, to: storeURL, hostScoreStoreURL: hostScoreStoreURL)
            await actor.completePersist()
        }
    }
    func flushPendingPersist() {
        guard persistDirty || persistTask != nil else { return }
        persistTask?.cancel()
        persistTask = nil
        persistDirty = false
        Self.writePersistedEntries(
            entries, hostScores: hostScores, to: storeURL, hostScoreStoreURL: hostScoreStoreURL)
    }
    private func persistenceSnapshotForWrite() async -> PersistenceSnapshot {
        persistDirty = false
        return PersistenceSnapshot(entries: entries, hostScores: hostScores)
    }
    private func completePersist() async {
        persistTask = nil
        if persistDirty { schedulePersist() }
    }
    nonisolated private static func writePersistedEntries(
        _ entries: [String: Entry], hostScores: [String: HostScore], to storeURL: URL, hostScoreStoreURL: URL) {
        do {
            try FileManager.default.createDirectory(
                at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder.bili.encode(entries)
            try data.write(to: storeURL, options: .atomic)
            let scoreData = try JSONEncoder.bili.encode(hostScores)
            try scoreData.write(to: hostScoreStoreURL, options: .atomic)
        } catch {}
    }
    private struct PersistenceSnapshot: Sendable {
        let entries: [String: Entry]
        let hostScores: [String: HostScore]
    }
    private struct Entry: Codable, Sendable {
        let preferredURLString: String
        let date: Date
    }
    private struct SessionAvoidance: Sendable {
        var reason: String
        var failureCount: Int
        var expiresAt: Date
    }
    private struct HostScore: Codable, Sendable {
        var averageMilliseconds, averageKilobytesPerSecond: Double
        var successCount, failureCount: Int
        var date: Date
        init(averageMilliseconds: Double = 900, averageKilobytesPerSecond: Double = 0, successCount: Int = 0,
            failureCount: Int = 0, date: Date = .distantPast) {
            self.averageMilliseconds = averageMilliseconds
            self.averageKilobytesPerSecond = averageKilobytesPerSecond
            self.successCount = successCount
            self.failureCount = failureCount
            self.date = date
        }
        var rankScore: Double {
            let attempts = max(successCount + failureCount, 1)
            let failureRate = Double(failureCount) / Double(attempts)
            let throughputBonus = min(averageKilobytesPerSecond / 256.0, 300)
            return averageMilliseconds + failureRate * 900 - throughputBonus
        }
        static var unmeasuredRankScore: Double { 900 }
        mutating func record(elapsedMilliseconds: Double, bytes: Int64, succeeded: Bool, date: Date) {
            let boundedElapsed = min(max(elapsedMilliseconds, 10), 8_000)
            let alpha = successCount + failureCount == 0 ? 1.0 : 0.28
            averageMilliseconds = averageMilliseconds * (1 - alpha) + boundedElapsed * alpha
            if succeeded {
                successCount += 1
                if bytes > 0, boundedElapsed > 0 {
                    let kbps = (Double(bytes) / 1024.0) / max(boundedElapsed / 1000.0, 0.001)
                    let throughputAlpha = averageKilobytesPerSecond <= 0 ? 1.0 : 0.24
                    averageKilobytesPerSecond =
                        averageKilobytesPerSecond * (1 - throughputAlpha) + kbps * throughputAlpha
                }
            } else { failureCount += 1 }
            if successCount + failureCount > 80 {
                successCount = max(successCount / 2, succeeded ? 1 : 0)
                failureCount = failureCount / 2
            }
            self.date = date
        }
    }
}

