import AVFoundation
import Combine
import CryptoKit
import Darwin
import Foundation
import ImageIO
import OSLog
import SwiftUI
import UIKit
import os

nonisolated enum VideoRangeFetchLeaseError: Error, Equatable, Sendable { case invalidSlice(offset: Int, length: Int?) }

nonisolated private struct VideoRangeFetchWaiterEntry: Sendable {
    enum State: Sendable { case prepared, waiting, cancelled, finished }
    let leaseID: UUID
    let offset: Int
    let length: Int?
    var state: State = .prepared
    var continuation: CheckedContinuation<Data, Error>?
}

nonisolated final class VideoRangeSharedFetch: Sendable {
    private typealias Completion = @Sendable (Result<Data, Error>) async -> Void
    private struct State: Sendable {
        var registeredLeases = Set<UUID>()
        var waiters: [UUID: VideoRangeFetchWaiterEntry] = [:]
        var publishedResult: Result<Data, Error>?
        var isFinishing = false
        var startWasCalled = false
        var cancellationRequested = false
        var producerTask: Task<Void, Never>?
        var completionHandler: Completion?
    }
    private let hasExternalOwner: Bool
    private let state = OSAllocatedUnfairLock(initialState: State())
    init(hasExternalOwner: Bool = false) { self.hasExternalOwner = hasExternalOwner }
    var isJoinable: Bool {
        state.withLock { s in
            s.publishedResult == nil && !s.cancellationRequested && (hasExternalOwner || !s.registeredLeases.isEmpty)
        }
    }
    var hasActiveLeasesOrWaiters: Bool {
        state.withLock { s in
            !s.registeredLeases.isEmpty
                || s.waiters.values.contains { $0.state == .prepared || $0.state == .waiting }
        }
    }
    func makeLease(offset: Int = 0, length: Int? = nil) -> VideoRangeFetchLease {
        let leaseID = UUID()
        state.withLock { s in
            if s.publishedResult == nil, !s.cancellationRequested { s.registeredLeases.insert(leaseID) }
        }
        return VideoRangeFetchLease(fetch: self, leaseID: leaseID, offset: offset, length: length)
    }
    func joinLease(offset: Int = 0, length: Int? = nil) -> VideoRangeFetchLease? {
        let leaseID = UUID()
        let joined = state.withLock { s -> Bool in
            guard s.publishedResult == nil, !s.cancellationRequested, hasExternalOwner || !s.registeredLeases.isEmpty
            else { return false }
            s.registeredLeases.insert(leaseID)
            return true
        }
        return joined ? VideoRangeFetchLease(fetch: self, leaseID: leaseID, offset: offset, length: length) : nil
    }
    func start(loader: @escaping @Sendable () async throws -> Data,
        onComplete: @escaping @Sendable (Result<Data, Error>) async -> Void) {
        enum StartAction {
            case alreadyStarted
            case scheduleCallback(Completion, Result<Data, Error>)
            case cancelImmediately
            case runLoader
        }
        let action: StartAction = state.withLock { s in
            guard !s.startWasCalled else { return .alreadyStarted }
            s.startWasCalled = true
            s.completionHandler = onComplete
            if let publishedResult = s.publishedResult, let callback = s.completionHandler {
                s.completionHandler = nil
                return .scheduleCallback(callback, publishedResult)
            }
            if !s.cancellationRequested {
                if hasExternalOwner || !s.registeredLeases.isEmpty { return .runLoader }
                s.cancellationRequested = true
            }
            return .cancelImmediately
        }
        switch action {
        case .alreadyStarted: return
        case .scheduleCallback(let cb, let res):
            scheduleCompletionCallback(cb, result: res)
            return
        case .cancelImmediately:
            beginCompletion(.failure(CancellationError()))
            return
        case .runLoader: break
        }
        let task = Task.detached(priority: .userInitiated) { [weak self, loader] in
            guard let self, self.shouldRunProducer() else { return }
            let result: Result<Data, Error>
            do { result = .success(try await loader()) } catch { result = .failure(error) }
            self.beginCompletion(result)
        }
        let attached = state.withLock { s -> Bool in
            if s.publishedResult == nil, !s.isFinishing, !s.cancellationRequested,
                hasExternalOwner || !s.registeredLeases.isEmpty {
                s.producerTask = task
                return true
            }
            if s.publishedResult == nil, !s.isFinishing { s.cancellationRequested = true }
            return false
        }
        guard !attached else { return }
        task.cancel()
        beginCompletion(.failure(CancellationError()))
    }
    func complete(_ result: Result<Data, Error>) { beginCompletion(result) }
    func cancel() {
        let task: (Bool, Task<Void, Never>?) = state.withLock { s in
            guard s.publishedResult == nil, !s.isFinishing else { return (false, nil) }
            s.cancellationRequested = true
            return (true, s.producerTask)
        }
        guard task.0 else { return }
        task.1?.cancel()
        beginCompletion(.failure(CancellationError()))
    }
    private func shouldRunProducer() -> Bool {
        state.withLock { s in
            s.publishedResult == nil && !s.isFinishing && !s.cancellationRequested
                && (hasExternalOwner || !s.registeredLeases.isEmpty)
        }
    }
    private func beginCompletion(_ proposedResult: Result<Data, Error>) {
        let outcome: (Bool, Result<Data, Error>, Completion?) = state.withLock { s in
            guard s.publishedResult == nil, !s.isFinishing else { return (false, proposedResult, nil) }
            let finalResult = s.cancellationRequested ? .failure(CancellationError()) : proposedResult
            s.isFinishing = true
            s.producerTask = nil
            let callback = s.completionHandler
            s.completionHandler = nil
            return (true, finalResult, callback)
        }
        guard outcome.0 else { return }
        if let callback = outcome.2 {
            scheduleCompletionCallback(callback, result: outcome.1)
        } else { publish(outcome.1) }
    }
    private func scheduleCompletionCallback(_ callback: @escaping Completion, result: Result<Data, Error>) {
        Task.detached(priority: nil) { [weak self] in
            await callback(result)
            self?.publish(result)
        }
    }
    private func publish(_ result: Result<Data, Error>) {
        let continuations: [(CheckedContinuation<Data, Error>, Result<Data, Error>)] = state.withLock { s in
            guard s.publishedResult == nil else { return [] }
            s.publishedResult = result
            s.isFinishing = false
            s.producerTask = nil
            s.completionHandler = nil
            s.registeredLeases.removeAll(keepingCapacity: false)
            var list: [(CheckedContinuation<Data, Error>, Result<Data, Error>)] = []
            var remainingWaiters: [UUID: VideoRangeFetchWaiterEntry] = [:]
            for (id, var waiter) in s.waiters {
                switch waiter.state {
                case .prepared:
                    waiter.state = .finished
                    remainingWaiters[id] = waiter
                case .waiting:
                    if let cont = waiter.continuation {
                        list.append((cont, slicedResult(result, offset: waiter.offset, length: waiter.length)))
                    }
                case .cancelled, .finished:
                    remainingWaiters[id] = waiter
                }
            }
            s.waiters = remainingWaiters
            return list
        }
        for (continuation, waiterResult) in continuations { continuation.resume(with: waiterResult) }
    }
    fileprivate func prepare(waiterID: UUID, leaseID: UUID, offset: Int, length: Int?) -> Bool {
        let taskWasCancelled = Task.isCancelled
        let shouldCancelProducer = state.withLock { s -> Bool in
            if taskWasCancelled {
                return removeLeaseIfUnusedLocked(leaseID, in: &s)
            }
            if s.publishedResult == nil, !s.cancellationRequested { s.registeredLeases.insert(leaseID) }
            s.waiters[waiterID] = VideoRangeFetchWaiterEntry(
                leaseID: leaseID, offset: offset, length: length)
            return false
        }
        if shouldCancelProducer { cancel() }
        return taskWasCancelled
    }
    fileprivate func awaitValue(waiterID: UUID) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let outcome: (Result<Data, Error>?, Bool) = state.withLock { s in
                guard var waiter = s.waiters[waiterID] else {
                    return (.failure(CancellationError()), false)
                }
                switch waiter.state {
                case .cancelled:
                    s.waiters.removeValue(forKey: waiterID)
                    return (.failure(CancellationError()), false)
                case .finished:
                    s.waiters.removeValue(forKey: waiterID)
                    guard let publishedResult = s.publishedResult else {
                        return (.failure(CancellationError()), false)
                    }
                    return (slicedResult(publishedResult, offset: waiter.offset, length: waiter.length), false)
                case .prepared, .waiting:
                    if Task.isCancelled {
                        s.waiters.removeValue(forKey: waiterID)
                        return (.failure(CancellationError()), removeLeaseIfUnusedLocked(waiter.leaseID, in: &s))
                    } else if let publishedResult = s.publishedResult {
                        s.waiters.removeValue(forKey: waiterID)
                        return (slicedResult(publishedResult, offset: waiter.offset, length: waiter.length), false)
                    } else {
                        waiter.state = .waiting
                        waiter.continuation = continuation
                        s.waiters[waiterID] = waiter
                        return (nil, false)
                    }
                }
            }
            guard let immediateResult = outcome.0 else { return }
            if outcome.1 { cancel() }
            continuation.resume(with: immediateResult)
        }
    }
    fileprivate func cancel(waiterID: UUID) {
        let (continuation, shouldCancelProducer) = state.withLock { s
            -> (CheckedContinuation<Data, Error>?, Bool) in
            guard var waiter = s.waiters[waiterID],
                waiter.state == .prepared || waiter.state == .waiting
            else { return (nil, false) }
            let cont = waiter.continuation
            if waiter.state == .prepared {
                waiter.state = .cancelled
                waiter.continuation = nil
                s.waiters[waiterID] = waiter
            } else {
                s.waiters.removeValue(forKey: waiterID)
            }
            return (cont, removeLeaseIfUnusedLocked(waiter.leaseID, in: &s))
        }
        continuation?.resume(throwing: CancellationError())
        if shouldCancelProducer { cancel() }
    }
    fileprivate func releaseLease(_ leaseID: UUID) {
        let shouldCancel = state.withLock { s in
            hasWaitingWaiterLocked(for: leaseID, in: s) ? false : removeLeaseIfUnusedLocked(leaseID, in: &s)
        }
        if shouldCancel { cancel() }
    }
    private func hasWaitingWaiterLocked(for leaseID: UUID, in s: State) -> Bool {
        s.waiters.values.contains { $0.leaseID == leaseID && ($0.state == .prepared || $0.state == .waiting) }
    }
    private func removeLeaseIfUnusedLocked(_ leaseID: UUID, in s: inout State) -> Bool {
        guard !hasWaitingWaiterLocked(for: leaseID, in: s), s.registeredLeases.remove(leaseID) != nil else {
            return false
        }
        let shouldCancel = s.publishedResult == nil && !s.isFinishing && !hasExternalOwner && s.registeredLeases.isEmpty
        if shouldCancel { s.cancellationRequested = true }
        return shouldCancel
    }
    private func slicedResult(_ result: Result<Data, Error>, offset: Int, length: Int?) -> Result<Data, Error> {
        result.flatMap { data in
            guard offset >= 0, offset <= data.count, length.map({ $0 >= 0 }) ?? true else {
                return .failure(VideoRangeFetchLeaseError.invalidSlice(offset: offset, length: length))
            }
            let available = data.count - offset
            let sliceLength = length ?? available
            guard sliceLength <= available else {
                return .failure(VideoRangeFetchLeaseError.invalidSlice(offset: offset, length: length))
            }
            return (offset == 0 && sliceLength == data.count)
                ? .success(data) : .success(data.subdata(in: offset..<(offset + sliceLength)))
        }
    }
}

nonisolated final class VideoRangeFetchLease: Sendable {
    private let fetch: VideoRangeSharedFetch
    private let leaseID: UUID
    private let offset: Int
    private let length: Int?
    fileprivate init(fetch: VideoRangeSharedFetch, leaseID: UUID, offset: Int, length: Int?) {
        self.fetch = fetch
        self.leaseID = leaseID
        self.offset = offset
        self.length = length
    }
    deinit { fetch.releaseLease(leaseID) }
    var value: Data {
        get async throws {
            let waiterID = UUID()
            if fetch.prepare(waiterID: waiterID, leaseID: leaseID, offset: offset, length: length) {
                throw CancellationError()
            }
            return try await withTaskCancellationHandler(
                operation: { try await fetch.awaitValue(waiterID: waiterID) },
                onCancel: { fetch.cancel(waiterID: waiterID) })
        }
    }
}

nonisolated enum VideoRangeCacheStoragePolicy: Sendable, Equatable {
    /// Persist into both hot in-memory LRU and on-disk `VideoRangeCache` (startup/init/bootstrap ranges).
    case memoryAndDisk
    /// Keep strictly in hot in-memory LRU with zero disk writes (sequential mid-playback segments).
    case memoryOnly
}

nonisolated struct VideoRangeCacheStatistics: Sendable {
    let entryCount, estimatedBytes, byteCapacity: Int
}

actor VideoRangeCache {
    static let shared = VideoRangeCache()
    private nonisolated struct CachedRangeEntry: Sendable {
        let range: HTTPByteRange
        let fileURL: URL
    }
    private struct HotMemoryEntry: Sendable {
        let range: HTTPByteRange
        let mediaHash: String
        let data: Data
        var lastAccess: TimeInterval
    }
    private struct PendingRangeEntry: Sendable {
        let range: HTTPByteRange
        let fetch: VideoRangeSharedFetch
    }
    private let maxCacheBytes: Int64
    private let maxHotMemoryBytes: Int = 48 * 1024 * 1024
    private let maxHotMemoryEntries: Int = 256
    private let maxSingleHotMemoryEntryBytes: Int = 8 * 1024 * 1024
    private let fileManager = FileManager.default
    private let rootURL: URL
    private let diskIOQueue: DispatchQueue
    private let diskReadQueue: DispatchQueue
    private let diskIndex: OSAllocatedUnfairLock<DiskCacheFileIndex>
    private let diskDirectory = DiskCacheDirectory()
    private var hotMemoryEntries: [String: HotMemoryEntry] = [:]
    private var hotMemoryKeysByMediaHash: [String: Set<String>] = [:]
    private var hotMemoryBytes = 0
    private var hotMemoryHits = 0
    private var pendingFetches: [String: VideoRangeSharedFetch] = [:]
    #if DEBUG
        private var recoveryTaskOwners: [String: RecoveryRangeTaskOwner] = [:]
    #endif
    private var cachedRangesByURLHash: [String: [CachedRangeEntry]] = [:]
    private var pendingRangesByURLHash: [String: [PendingRangeEntry]] = [:]
    private var storeCountSinceTrim = 0
    private var trimTask: Task<Void, Never>?
    init(
        rootURL: URL? = nil,
        maxCacheBytes: Int64 = 512 * 1024 * 1024,
        targetQueue: DispatchQueue? = nil
    ) {
        self.rootURL = rootURL ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VideoRangeCache", isDirectory: true)
        self.maxCacheBytes = max(0, maxCacheBytes)
        self.diskIOQueue = DispatchQueue(label: "cc.bili.video-range-disk-io", qos: .utility, target: targetQueue)
        self.diskReadQueue = DispatchQueue(
            label: "cc.bili.video-range-disk-read", qos: .userInitiated, attributes: .concurrent)
        self.diskIndex = OSAllocatedUnfairLock(
            initialState: DiskCacheFileIndex(capacityBytes: Int(clamping: max(0, maxCacheBytes))))
        let targetRoot = self.rootURL
        let index = self.diskIndex
        diskIOQueue.async {
            let files = DiskCacheFileIndex.scan(targetRoot)
            index.withLock { $0.mergeScannedFiles(files) }
        }
    }
    nonisolated static func canonicalMediaIdentity(for url: URL) -> String {
        guard let host = url.host?.lowercased(),
            host.contains(".bilivideo.") || host.contains(".acgvideo.") || host.contains(".akamaized.")
        else { return url.absoluteString }
        let path = url.path
        let lowerPath = path.lowercased()
        let isStableMediaPath =
            path.count > 16
            && (lowerPath.contains("/upgcxcode/") || lowerPath.contains("/v1/resource/")
                || lowerPath.hasSuffix(".m4s") || lowerPath.hasSuffix(".mp4") || lowerPath.hasSuffix(".flv"))
        return isStableMediaPath ? "bili-media:\(path)" : url.absoluteString
    }
    func data(url: URL, range: HTTPByteRange) async -> Data? {
        let mHash = mediaHash(for: url)
        let storageKey = "\(mHash)-\(range.start)-\(range.endInclusive)"
        let now = CFAbsoluteTimeGetCurrent()
        if let hot = lookupHotMemory(storageKey: storageKey, url: url, range: range, now: now) {
            return hot
        }
        let fileURL = cacheFileURL(forStorageKey: storageKey)
        let fileName = fileURL.lastPathComponent
        let diskCheck = diskIndex.withLock { $0.touch(fileName) }
        if diskCheck.found || !diskCheck.indexed {
            let readQueue = diskReadQueue
            let mapped: Data? = await withCheckedContinuation { continuation in
                readQueue.async {
                    guard FileManager.default.fileExists(atPath: fileURL.path),
                        let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe),
                        !data.isEmpty
                    else {
                        continuation.resume(returning: nil)
                        return
                    }
                    continuation.resume(returning: data)
                }
            }
            if let mapped {
                if !diskCheck.found {
                    diskIndex.withLock { s in
                        if !s.isIndexed, !s.touch(fileName).found { s.record(fileName, bytes: mapped.count) }
                    }
                }
                storeInHotMemory(
                    mapped, storageKey: storageKey, mediaHash: mHash, range: range,
                    now: CFAbsoluteTimeGetCurrent())
                return mapped
            } else if diskCheck.found {
                scheduleMissingFileCleanup(fileName: fileName, fileURL: fileURL)
            }
            // Re-check hot memory in case a concurrent store landed while suspended on disk read.
            if let hot = lookupHotMemory(
                storageKey: storageKey, url: url, range: range, now: CFAbsoluteTimeGetCurrent())
            {
                return hot
            }
        }
        return await containingCachedData(mediaHash: mHash, range: range)
    }
    private func lookupHotMemory(storageKey: String, url: URL, range: HTTPByteRange, now: TimeInterval) -> Data? {
        if var hot = hotMemoryEntries[storageKey] {
            hot.lastAccess = now
            hotMemoryEntries[storageKey] = hot
            hotMemoryHits += 1
            return hot.data
        }
        if let hotSubrange = containingHotMemoryData(url: url, range: range, now: now) {
            hotMemoryHits += 1
            return hotSubrange
        }
        return nil
    }
    func cachedOrFetch(
        url: URL, range: HTTPByteRange, storagePolicy: VideoRangeCacheStoragePolicy = .memoryAndDisk,
        loader: @escaping @Sendable () async throws -> Data
    ) async throws -> Data {
        try await cachedOrFetchWithSource(url: url, range: range, storagePolicy: storagePolicy, loader: loader).data
    }
    func cachedOrFetchWithSource(
        url: URL, range: HTTPByteRange, storagePolicy: VideoRangeCacheStoragePolicy = .memoryAndDisk,
        loader: @escaping @Sendable () async throws -> Data
    ) async throws -> (data: Data, source: VideoRangeCacheFetchSource) {
        #if DEBUG
            let recoveryContext = RecoveryRangeTaskContext.current
        #endif
        if let cached = await data(url: url, range: range) {
            #if DEBUG
                recoveryContext?.record("rangeTaskCacheHit", url: url, range: range)
            #endif
            return (cached, .cache)
        }
        try Task.checkCancellation()
        let key = pendingKey(url: url, range: range)
        if let pendingFetch = pendingFetches[key], let lease = pendingFetch.joinLease() {
            #if DEBUG
                recoveryContext?.record("rangeTaskJoined", owner: recoveryTaskOwners[key], url: url, range: range,
                    fields: ["joinKind": "exact"])
            #endif
            return (try await lease.value, .pending)
        }
        if let pendingLease = containingPendingFetch(url: url, range: range) {
            return (try await pendingLease.value, .pending)
        }
        let pendingFetch = VideoRangeSharedFetch()
        let lease = pendingFetch.makeLease()
        #if DEBUG
            let recoveryOwner = RecoveryRangeTaskOwner(context: recoveryContext)
            recoveryTaskOwners[key] = recoveryOwner
            recoveryContext?.record("rangeTaskCreated", owner: recoveryOwner, url: url, range: range)
        #endif
        pendingFetches[key] = pendingFetch
        indexPendingRange(url: url, range: range, fetch: pendingFetch)
        #if DEBUG
            let completionContext = recoveryContext
        #endif
        pendingFetch.start(loader: loader) { result in
            #if DEBUG
                await RecoveryRangeTaskContext.$current.withValue(completionContext) {
                    await self.finishBufferedFetch(
                        pendingFetch, url: url, range: range, storagePolicy: storagePolicy, result: result)
                }
            #else
                await self.finishBufferedFetch(
                    pendingFetch, url: url, range: range, storagePolicy: storagePolicy, result: result)
            #endif
        }
        return (try await lease.value, .remote)
    }
    private func finishBufferedFetch(
        _ fetch: VideoRangeSharedFetch, url: URL, range: HTTPByteRange,
        storagePolicy: VideoRangeCacheStoragePolicy, result: Result<Data, Error>
    ) {
        let key = pendingKey(url: url, range: range)
        guard pendingFetches[key] === fetch else { return }
        #if DEBUG
            let owner = recoveryTaskOwners.removeValue(forKey: key)
            switch result {
            case .success(let data):
                RecoveryRangeTaskContext.current?.record(
                    "rangeTaskCompleted", owner: owner, url: url, range: range, fields: ["bytes": String(data.count)])
            case .failure(let error):
                RecoveryRangeTaskContext.current?.record(
                    RecoveryTraceDiagnostics.rangeFailureEvent(error) == "rangeCancelled"
                        ? "rangeTaskCancelled" : "rangeTaskFailed", owner: owner, url: url, range: range)
            }
        #endif
        pendingFetches[key] = nil
        removePendingRange(url: url, range: range)
        if case .success(let data) = result {
            store(data, url: url, range: range, storagePolicy: storagePolicy)
        }
    }
    func reserveExternalFetch(url: URL, range: HTTPByteRange, maxCacheBytes: Int64) async
        -> VideoRangeExternalFetchReservation {
        #if DEBUG
            let recoveryContext = RecoveryRangeTaskContext.current
        #endif
        if let cached = await data(url: url, range: range) {
            #if DEBUG
                recoveryContext?.record("rangeTaskCacheHit", url: url, range: range)
            #endif
            return .cached(cached)
        }
        let key = pendingKey(url: url, range: range)
        if let pendingFetch = pendingFetches[key], let lease = pendingFetch.joinLease() {
            #if DEBUG
                recoveryContext?.record("rangeTaskJoined", owner: recoveryTaskOwners[key], url: url, range: range,
                    fields: ["joinKind": "exact"])
            #endif
            return .pending(lease)
        }
        if let pendingFetch = containingPendingFetch(url: url, range: range) { return .pending(pendingFetch) }
        guard range.length <= maxCacheBytes else {
            #if DEBUG
                recoveryContext?.record(
                    "rangeTaskUnreserved", url: url, range: range, fields: ["reason": "rangeExceedsReservationLimit"])
            #endif
            return .unreserved
        }
        let pendingFetch = VideoRangeSharedFetch(hasExternalOwner: true)
        #if DEBUG
            let recoveryOwner = RecoveryRangeTaskOwner(context: recoveryContext)
            recoveryTaskOwners[key] = recoveryOwner
            recoveryContext?.record("rangeTaskCreated", owner: recoveryOwner, url: url, range: range)
        #endif
        pendingFetches[key] = pendingFetch
        indexPendingRange(url: url, range: range, fetch: pendingFetch)
        return .reserved(VideoRangeExternalFetchToken(key: key, url: url, range: range, completion: pendingFetch))
    }
    func finishExternalFetch(
        _ token: VideoRangeExternalFetchToken, data: Data,
        storagePolicy: VideoRangeCacheStoragePolicy = .memoryAndDisk
    ) {
        completeExternalFetch(
            token, result: .success(data), storagePolicy: storagePolicy, debugEvent: "rangeTaskCompleted")
    }
    @discardableResult
    func finishExternalFetch(
        _ token: VideoRangeExternalFetchToken, adoptingTempFile tempURL: URL, additionalURLs: [URL] = []
    ) async -> Bool {
        guard pendingFetches[token.key] === token.completion else {
            diskIOQueue.async { try? FileManager.default.removeItem(at: tempURL) }
            return false
        }
        let targets = deduplicatedStorageTargets(primaryURL: token.url, additionalURLs: additionalURLs, range: token.range)
        let (adopted, primaryFileURL) = await adoptTempFileOnIOQueue(at: tempURL, targets: targets)
        guard pendingFetches[token.key] === token.completion else { return false }
        #if DEBUG
            RecoveryRangeTaskContext.current?.record(
                adopted ? "rangeTaskCompleted" : "rangeTaskFailed",
                owner: recoveryTaskOwners.removeValue(forKey: token.key), url: token.url, range: token.range)
        #endif
        pendingFetches[token.key] = nil
        removePendingRange(url: token.url, range: token.range)
        guard adopted, let primaryFileURL else {
            token.completion.complete(.failure(CocoaError(.fileWriteUnknown)))
            return false
        }
        for target in targets {
            evictHotMemoryEntry(storageKey: target.storageKey)
            indexCachedRange(mediaHash: target.mediaHash, range: token.range, fileURL: target.fileURL)
        }
        scheduleTrimIfNeeded()
        ResourceCacheAutoTrim.schedule()
        if token.completion.hasActiveLeasesOrWaiters {
            let readQueue = diskReadQueue
            let waiterData: Data? = await withCheckedContinuation { continuation in
                readQueue.async {
                    let loaded = try? Data(contentsOf: primaryFileURL, options: .mappedIfSafe)
                    continuation.resume(returning: loaded)
                }
            }
            if let waiterData, !waiterData.isEmpty {
                token.completion.complete(.success(waiterData))
            } else {
                token.completion.complete(.failure(CocoaError(.fileReadUnknown)))
            }
        } else {
            token.completion.complete(.success(Data()))
        }
        return true
    }
    func failExternalFetch(_ token: VideoRangeExternalFetchToken, error: Error) {
        completeExternalFetch(
            token, result: .failure(error), storagePolicy: .memoryAndDisk, debugEvent: "rangeTaskFailed")
    }
    private func completeExternalFetch(
        _ token: VideoRangeExternalFetchToken, result: Result<Data, Error>,
        storagePolicy: VideoRangeCacheStoragePolicy, debugEvent: String
    ) {
        guard pendingFetches[token.key] === token.completion else { return }
        #if DEBUG
            RecoveryRangeTaskContext.current?.record(debugEvent,
                owner: recoveryTaskOwners.removeValue(forKey: token.key), url: token.url, range: token.range)
        #endif
        pendingFetches[token.key] = nil
        removePendingRange(url: token.url, range: token.range)
        token.completion.complete(result)
        if case .success(let data) = result {
            store(data, url: token.url, range: token.range, storagePolicy: storagePolicy)
        }
    }
    func store(
        _ data: Data, url: URL, range: HTTPByteRange,
        storagePolicy: VideoRangeCacheStoragePolicy = .memoryAndDisk
    ) {
        guard !data.isEmpty else { return }
        let now = CFAbsoluteTimeGetCurrent()
        let mHash = mediaHash(for: url)
        let storageKey = "\(mHash)-\(range.start)-\(range.endInclusive)"
        storeInHotMemory(data, storageKey: storageKey, mediaHash: mHash, range: range, now: now)
        guard storagePolicy == .memoryAndDisk else { return }
        let fileURL = cacheFileURL(forStorageKey: storageKey)
        indexCachedRange(mediaHash: mHash, range: range, fileURL: fileURL)
        let index = diskIndex
        let directory = diskDirectory
        let fileName = fileURL.lastPathComponent
        let byteCount = data.count
        diskIOQueue.async {
            do {
                try directory.write(data, to: fileURL) {
                    index.withLock { $0.clear() }
                }
                index.withLock { $0.record(fileName, bytes: byteCount) }
            } catch {}
        }
        scheduleTrimIfNeeded()
        ResourceCacheAutoTrim.schedule()
    }
    @discardableResult
    func adoptTempFile(
        at tempURL: URL, url: URL, additionalURLs: [URL] = [], range: HTTPByteRange
    ) async -> Bool {
        let targets = deduplicatedStorageTargets(primaryURL: url, additionalURLs: additionalURLs, range: range)
        let (adopted, _) = await adoptTempFileOnIOQueue(at: tempURL, targets: targets)
        guard adopted else { return false }
        for target in targets {
            evictHotMemoryEntry(storageKey: target.storageKey)
            indexCachedRange(mediaHash: target.mediaHash, range: range, fileURL: target.fileURL)
        }
        scheduleTrimIfNeeded()
        ResourceCacheAutoTrim.schedule()
        return true
    }
    private nonisolated struct StorageTarget: Sendable {
        let mediaHash: String
        let storageKey: String
        let fileURL: URL
    }
    private func deduplicatedStorageTargets(
        primaryURL: URL, additionalURLs: [URL], range: HTTPByteRange
    ) -> [StorageTarget] {
        var seenHashes = Set<String>()
        var targets: [StorageTarget] = []
        for candidate in [primaryURL] + additionalURLs {
            let mHash = mediaHash(for: candidate)
            guard seenHashes.insert(mHash).inserted else { continue }
            let storageKey = "\(mHash)-\(range.start)-\(range.endInclusive)"
            targets.append(
                StorageTarget(mediaHash: mHash, storageKey: storageKey, fileURL: cacheFileURL(forStorageKey: storageKey))
            )
        }
        return targets
    }
    private func evictHotMemoryEntry(storageKey: String) {
        guard let removed = hotMemoryEntries.removeValue(forKey: storageKey) else { return }
        hotMemoryBytes = max(0, hotMemoryBytes - removed.data.count)
        hotMemoryKeysByMediaHash[removed.mediaHash]?.remove(storageKey)
        if hotMemoryKeysByMediaHash[removed.mediaHash]?.isEmpty == true {
            hotMemoryKeysByMediaHash[removed.mediaHash] = nil
        }
    }
    private func adoptTempFileOnIOQueue(
        at tempURL: URL, targets: [StorageTarget]
    ) async -> (adopted: Bool, primaryFileURL: URL?) {
        guard let primary = targets.first else {
            diskIOQueue.async { try? FileManager.default.removeItem(at: tempURL) }
            return (false, nil)
        }
        let rootURL = rootURL
        let index = diskIndex
        let directory = diskDirectory
        let queue = diskIOQueue
        return await withCheckedContinuation { continuation in
            queue.async {
                let result = Self.performAtomicAdoptOnIOQueue(
                    tempURL: tempURL, targets: targets, rootURL: rootURL, diskDirectory: directory, index: index)
                continuation.resume(returning: (result, result ? primary.fileURL : nil))
            }
        }
    }
    private nonisolated static func performAtomicAdoptOnIOQueue(
        tempURL: URL, targets: [StorageTarget], rootURL: URL, diskDirectory: DiskCacheDirectory,
        index: OSAllocatedUnfairLock<DiskCacheFileIndex>
    ) -> Bool {
        let fm = FileManager.default
        defer {
            if fm.fileExists(atPath: tempURL.path) {
                try? fm.removeItem(at: tempURL)
            }
        }
        guard let primary = targets.first,
            let fileSize = try? tempURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
            fileSize > 0
        else {
            return false
        }
        do {
            try ensureCacheDirectory(at: rootURL, diskDirectory: diskDirectory) {
                index.withLock { $0.clear() }
            }
            for extra in targets.dropFirst() {
                let stagingURL = rootURL.appendingPathComponent(".adopt-\(UUID().uuidString).tmp")
                defer { try? fm.removeItem(at: stagingURL) }
                try fm.copyItem(at: tempURL, to: stagingURL)
                try moveFileAtomically(
                    from: stagingURL, to: extra.fileURL, rootURL: rootURL, diskDirectory: diskDirectory, index: index)
                index.withLock { $0.record(extra.fileURL.lastPathComponent, bytes: fileSize) }
            }
            try moveFileAtomically(
                from: tempURL, to: primary.fileURL, rootURL: rootURL, diskDirectory: diskDirectory, index: index)
            index.withLock { $0.record(primary.fileURL.lastPathComponent, bytes: fileSize) }
            return true
        } catch {
            return false
        }
    }
    private nonisolated static func ensureCacheDirectory(
        at directory: URL, diskDirectory: DiskCacheDirectory, onDirectoryLoss: () -> Void
    ) throws {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: directory.path) else { return }
        diskDirectory.reset()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        onDirectoryLoss()
    }
    private nonisolated static func moveFileAtomically(
        from sourceURL: URL, to destinationURL: URL, rootURL: URL, diskDirectory: DiskCacheDirectory,
        index: OSAllocatedUnfairLock<DiskCacheFileIndex>
    ) throws {
        func renameOnce() -> Int32 {
            sourceURL.withUnsafeFileSystemRepresentation { src in
                destinationURL.withUnsafeFileSystemRepresentation { dst in
                    guard let src, let dst else { return Int32(-1) }
                    return Darwin.rename(src, dst)
                }
            }
        }
        if renameOnce() == 0 { return }
        var lastErrno = errno
        if lastErrno == ENOENT {
            try ensureCacheDirectory(at: rootURL, diskDirectory: diskDirectory) {
                index.withLock { $0.clear() }
            }
            if renameOnce() == 0 { return }
            lastErrno = errno
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            try? fm.removeItem(at: destinationURL)
        }
        do {
            try fm.moveItem(at: sourceURL, to: destinationURL)
        } catch {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(lastErrno), userInfo: [NSUnderlyingErrorKey: error])
        }
    }
    func clearHotMemoryCache() {
        hotMemoryEntries.removeAll(keepingCapacity: false)
        hotMemoryKeysByMediaHash.removeAll(keepingCapacity: false)
        hotMemoryBytes = 0
    }
    func hotMemoryStatistics() -> (entryCount: Int, bytes: Int, hits: Int) {
        (hotMemoryEntries.count, hotMemoryBytes, hotMemoryHits)
    }
    func waitForPendingDiskWrites() async {
        await withCheckedContinuation { continuation in diskIOQueue.async { continuation.resume() } }
    }
    func statistics() -> VideoRangeCacheStatistics {
        let snapshot = diskIndex.withLock { ($0.count, $0.totalBytes, $0.isIndexed) }
        if snapshot.2 {
            return VideoRangeCacheStatistics(
                entryCount: max(snapshot.0, hotMemoryEntries.count),
                estimatedBytes: snapshot.1,
                byteCapacity: Int(min(Int64(Int.max), maxCacheBytes)))
        }
        let entries = cacheEntries()
        let totalSize = entries.reduce(Int64(0)) { $0 + $1.size }
        return VideoRangeCacheStatistics(entryCount: max(entries.count, hotMemoryEntries.count),
            estimatedBytes: Int(min(Int64(Int.max), totalSize)), byteCapacity: Int(min(Int64(Int.max), maxCacheBytes)))
    }
    func clear() async {
        trimTask?.cancel()
        trimTask = nil
        clearHotMemoryCache()
        cachedRangesByURLHash.removeAll(keepingCapacity: true)
        storeCountSinceTrim = 0
        let rootURL = rootURL
        let index = diskIndex
        let directory = diskDirectory
        let queue = diskIOQueue
        await withCheckedContinuation { continuation in
            queue.async {
                try? FileManager.default.removeItem(at: rootURL)
                directory.reset()
                index.withLock { $0.clear() }
                continuation.resume()
            }
        }
    }
    func invalidate(urls: Set<String>) async {
        guard !urls.isEmpty else { return }
        trimTask?.cancel()
        trimTask = nil
        var mediaHashesToPurge = Set<String>()
        for urlString in urls {
            guard let url = URL(string: urlString) else { continue }
            let rawHash = Self.stableCacheHash(url.absoluteString)
            for pendingEntry in pendingRangesByURLHash.removeValue(forKey: rawHash) ?? [] {
                let key = pendingKey(url: url, range: pendingEntry.range)
                #if DEBUG
                    recoveryTaskOwners[key] = nil
                #endif
                pendingFetches[key]?.cancel()
                pendingFetches[key] = nil
            }
            let mHash = mediaHash(for: url)
            mediaHashesToPurge.insert(mHash)
            mediaHashesToPurge.insert(rawHash)
            for hash in [mHash, rawHash] {
                if let hotKeys = hotMemoryKeysByMediaHash.removeValue(forKey: hash) {
                    for hotKey in hotKeys {
                        if let removed = hotMemoryEntries.removeValue(forKey: hotKey) {
                            hotMemoryBytes = max(0, hotMemoryBytes - removed.data.count)
                        }
                    }
                }
                cachedRangesByURLHash.removeValue(forKey: hash)
            }
        }
        let rootURL = rootURL
        let index = diskIndex
        let prefixes = mediaHashesToPurge.map { "\($0)-" }
        let queue = diskIOQueue
        await withCheckedContinuation { continuation in
            queue.async {
                let removedNames = index.withLock { state in
                    state.removeMatching { name in prefixes.contains { name.hasPrefix($0) } }
                }
                for name in removedNames { try? FileManager.default.removeItem(at: rootURL.appendingPathComponent(name)) }
                if removedNames.isEmpty,
                    let allFiles = try? FileManager.default.contentsOfDirectory(
                        at: rootURL, includingPropertiesForKeys: nil)
                {
                    for fileURL in allFiles where prefixes.contains(where: { fileURL.lastPathComponent.hasPrefix($0) }) {
                        try? FileManager.default.removeItem(at: fileURL)
                    }
                }
                continuation.resume()
            }
        }
    }
    func trim(to targetBytes: Int64) async { await trimCacheAsync(to: max(0, targetBytes)) }
    private func storeInHotMemory(
        _ data: Data, storageKey: String, mediaHash: String, range: HTTPByteRange, now: TimeInterval
    ) {
        let constrained = PlaybackEnvironment.current.isLowPowerModeEnabled
            || PlaybackEnvironment.current.isThermallyConstrained
        let budgetBytes = constrained ? 16 * 1024 * 1024 : maxHotMemoryBytes
        let budgetEntries = constrained ? 96 : maxHotMemoryEntries
        guard data.count <= maxSingleHotMemoryEntryBytes, data.count <= budgetBytes else { return }
        if let existing = hotMemoryEntries[storageKey] {
            hotMemoryBytes = max(0, hotMemoryBytes - existing.data.count)
        }
        hotMemoryEntries[storageKey] = HotMemoryEntry(range: range, mediaHash: mediaHash, data: data, lastAccess: now)
        hotMemoryKeysByMediaHash[mediaHash, default: []].insert(storageKey)
        hotMemoryBytes += data.count
        if hotMemoryEntries.count > budgetEntries || hotMemoryBytes > budgetBytes {
            for (victimKey, _) in hotMemoryEntries.sorted(by: { $0.value.lastAccess < $1.value.lastAccess }) {
                guard hotMemoryEntries.count > budgetEntries || hotMemoryBytes > budgetBytes else { break }
                guard victimKey != storageKey, let removed = hotMemoryEntries.removeValue(forKey: victimKey) else {
                    continue
                }
                hotMemoryBytes = max(0, hotMemoryBytes - removed.data.count)
                hotMemoryKeysByMediaHash[removed.mediaHash]?.remove(victimKey)
                if hotMemoryKeysByMediaHash[removed.mediaHash]?.isEmpty == true {
                    hotMemoryKeysByMediaHash[removed.mediaHash] = nil
                }
            }
        }
    }
    private func containingHotMemoryData(url: URL, range: HTTPByteRange, now: TimeInterval) -> Data? {
        guard range.length > 0, let keys = hotMemoryKeysByMediaHash[mediaHash(for: url)], !keys.isEmpty else {
            return nil
        }
        let candidateKey = keys.compactMap { key -> (String, HotMemoryEntry)? in
            guard let entry = hotMemoryEntries[key],
                entry.range.start <= range.start && entry.range.endInclusive >= range.endInclusive
            else { return nil }
            return (key, entry)
        }.min(by: { $0.1.range.length < $1.1.range.length })?.0
        guard let candidateKey, var entry = hotMemoryEntries[candidateKey],
            let lowerBound = Int(exactly: range.start - entry.range.start),
            let length = Int(exactly: range.length), length > 0,
            lowerBound >= 0, lowerBound + length <= entry.data.count
        else { return nil }
        entry.lastAccess = now
        hotMemoryEntries[candidateKey] = entry
        return entry.data.subdata(in: lowerBound..<(lowerBound + length))
    }
    private func containingCachedData(mediaHash: String, range: HTTPByteRange) async -> Data? {
        guard range.length > 0,
            let entries = cachedRangesByURLHash[mediaHash], !entries.isEmpty
        else { return nil }
        let candidates = entries.filter { $0.range.start <= range.start && $0.range.endInclusive >= range.endInclusive }
            .sorted { $0.range.length < $1.range.length }
        guard !candidates.isEmpty else { return nil }
        let index = diskIndex
        let readQueue = diskReadQueue
        return await withCheckedContinuation { continuation in
            readQueue.async {
                for candidate in candidates {
                    guard FileManager.default.fileExists(atPath: candidate.fileURL.path),
                        let lowerBound = Int(exactly: range.start - candidate.range.start),
                        let length = Int(exactly: range.length), length > 0,
                        let cachedData = try? Data(contentsOf: candidate.fileURL, options: .mappedIfSafe),
                        lowerBound >= 0, lowerBound + length <= cachedData.count
                    else { continue }
                    let fileName = candidate.fileURL.lastPathComponent
                    index.withLock { _ = $0.touch(fileName) }
                    PlayerMetricsLog.logger.info(
                        "videoRangeCacheSubrangeHit bytes=\(length, privacy: .public) sourceBytes=\(cachedData.count, privacy: .public)"
                    )
                    continuation.resume(returning: cachedData.subdata(in: lowerBound..<(lowerBound + length)))
                    return
                }
                continuation.resume(returning: nil)
            }
        }
    }
    private func containingPendingFetch(url: URL, range: HTTPByteRange) -> VideoRangeFetchLease? {
        guard range.length > 0,
            let entries = pendingRangesByURLHash[Self.stableCacheHash(url.absoluteString)], !entries.isEmpty,
            let candidate = entries.filter({
                $0.fetch.isJoinable && $0.range.start <= range.start && $0.range.endInclusive >= range.endInclusive
            }).min(by: { $0.range.length < $1.range.length }),
            let offset = Int(exactly: range.start - candidate.range.start), let length = Int(exactly: range.length)
        else { return nil }
        #if DEBUG
            RecoveryRangeTaskContext.current?.record(
                "rangeTaskJoined", owner: recoveryTaskOwners[pendingKey(url: url, range: candidate.range)], url: url,
                range: range, fields: [
                    "joinKind": "containing", "ownerRangeStart": String(candidate.range.start),
                    "ownerRangeLength": String(candidate.range.length), ])
        #endif
        return candidate.fetch.joinLease(offset: offset, length: length)
    }
    private func indexCachedRange(mediaHash: String, range: HTTPByteRange, fileURL: URL) {
        var entries = cachedRangesByURLHash[mediaHash] ?? []
        guard !entries.contains(where: { $0.range == range }) else { return }
        entries.append(CachedRangeEntry(range: range, fileURL: fileURL))
        if entries.count > 128 { entries.removeFirst(entries.count - 128) }
        cachedRangesByURLHash[mediaHash] = entries
    }
    private func indexPendingRange(url: URL, range: HTTPByteRange, fetch: VideoRangeSharedFetch) {
        let urlHash = Self.stableCacheHash(url.absoluteString)
        var entries = pendingRangesByURLHash[urlHash] ?? []
        entries.removeAll { $0.range == range }
        entries.append(PendingRangeEntry(range: range, fetch: fetch))
        pendingRangesByURLHash[urlHash] = entries
    }
    private func removePendingRange(url: URL, range: HTTPByteRange) {
        let urlHash = Self.stableCacheHash(url.absoluteString)
        guard var entries = pendingRangesByURLHash[urlHash] else { return }
        entries.removeAll { $0.range == range }
        pendingRangesByURLHash[urlHash] = entries.isEmpty ? nil : entries
    }
    private func scheduleTrimIfNeeded() {
        storeCountSinceTrim += 1
        let currentDiskBytes = Int64(diskIndex.withLock(\.totalBytes))
        guard trimTask == nil,
            storeCountSinceTrim >= 32 || currentDiskBytes > maxCacheBytes + 64 * 1024 * 1024
        else { return }
        trimTask = Task(priority: .utility) {
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            await self.trimCacheAsync(to: self.maxCacheBytes)
            self.trimTask = nil
        }
    }
    private func scheduleMissingFileCleanup(fileName: String, fileURL: URL) {
        let index = diskIndex
        diskIOQueue.async {
            guard !FileManager.default.fileExists(atPath: fileURL.path) else { return }
            index.withLock { $0.remove(fileName) }
        }
    }
    private func cacheFileURL(forStorageKey key: String) -> URL {
        rootURL.appendingPathComponent("\(key).bin")
    }
    private func mediaHash(for url: URL) -> String {
        Self.stableCacheHash(Self.canonicalMediaIdentity(for: url))
    }
    private func mediaCacheKey(url: URL, range: HTTPByteRange) -> String {
        "\(mediaHash(for: url))-\(range.start)-\(range.endInclusive)"
    }
    private func pendingKey(url: URL, range: HTTPByteRange) -> String {
        "\(Self.stableCacheHash(url.absoluteString))-\(range.start)-\(range.endInclusive)"
    }
    private nonisolated static func stableCacheHash(_ string: String) -> String {
        let value = string.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return String(value, radix: 16)
    }
    private nonisolated static func evictFilesOnIOQueue(
        at rootURL: URL, index: OSAllocatedUnfairLock<DiskCacheFileIndex>, to targetBytes: Int
    ) -> Bool {
        let victims = index.withLock { $0.evict(to: targetBytes) }
        for name in victims { try? FileManager.default.removeItem(at: rootURL.appendingPathComponent(name)) }
        return !victims.isEmpty
    }
    private func trimCacheAsync(to targetBytes: Int64) async {
        storeCountSinceTrim = 0
        let rootURL = rootURL
        let index = diskIndex
        let target = Int(clamping: max(0, targetBytes))
        let queue = diskIOQueue
        let shouldPurgeRangeIndex: Bool = await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: Self.evictFilesOnIOQueue(at: rootURL, index: index, to: target))
            }
        }
        if shouldPurgeRangeIndex { cachedRangesByURLHash.removeAll(keepingCapacity: true) }
    }
    private func cacheEntries() -> [(url: URL, date: Date, size: Int64)] {
        guard let files = try? fileManager.contentsOfDirectory(
            at: rootURL, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])
        else { return [] }
        return files.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else {
                return nil
            }
            return (url, values.contentModificationDate ?? .distantPast, Int64(values.fileSize ?? 0))
        }
    }
}

enum VideoRangeExternalFetchReservation: Sendable {
    case cached(Data)
    case pending(VideoRangeFetchLease)
    case reserved(VideoRangeExternalFetchToken)
    case unreserved
}

nonisolated enum VideoRangeCacheFetchSource: Sendable, Equatable {
    case cache, pending, remote
}

struct VideoRangeExternalFetchToken: Sendable {
    let key: String
    let url: URL
    let range: HTTPByteRange
    let completion: VideoRangeSharedFetch
}
