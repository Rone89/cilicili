import CoreFoundation
import Foundation
import os

nonisolated struct BiliAPIResponseCachePolicy: Sendable {
    let freshTTL, staleTTL: TimeInterval
    init(freshTTL: TimeInterval, staleTTL: TimeInterval) {
        self.freshTTL = max(0, freshTTL)
        self.staleTTL = max(self.freshTTL, staleTTL)
    }
    static let brief = BiliAPIResponseCachePolicy(freshTTL: 30, staleTTL: 5 * 60)
    static let short = BiliAPIResponseCachePolicy(freshTTL: 90, staleTTL: 10 * 60)
    static let detail = BiliAPIResponseCachePolicy(freshTTL: 5 * 60, staleTTL: 60 * 60)
    static let long = BiliAPIResponseCachePolicy(freshTTL: 30 * 60, staleTTL: 6 * 60 * 60)
}

nonisolated struct BiliAPIResponseCacheHit: Sendable {
    let data: Data
    let freshUntil, staleUntil: Date
    let isFresh: Bool

    // Promotion between cache tiers must not restart either deadline.
    func remainingPolicy(cappedBy policy: BiliAPIResponseCachePolicy, at now: Date) -> BiliAPIResponseCachePolicy {
        BiliAPIResponseCachePolicy(
            freshTTL: min(policy.freshTTL, freshUntil.timeIntervalSince(now)),
            staleTTL: min(policy.staleTTL, staleUntil.timeIntervalSince(now)))
    }
}

nonisolated struct BiliAPIResponseMemoryCacheStatistics: Sendable {
    let count, estimatedBytes, byteCapacity, freshCount, staleCount, hits, staleHits, misses, stores, evictions: Int
}

fileprivate nonisolated func trimBudgetedEntries<K: Hashable, V>(
    _ entries: inout [K: V], bytes: inout Int, evictions: inout Int, maxEntries: Int, maxBytes: Int,
    isExpired: (V) -> Bool, lastAccessedAt: (V) -> Date, size: (V) -> Int) {
    for (key, entry) in entries where isExpired(entry) {
        bytes -= size(entry)
        entries[key] = nil
        evictions += 1
    }
    if entries.count > maxEntries || bytes > maxBytes {
        for (key, _) in entries.sorted(by: { lastAccessedAt($0.value) < lastAccessedAt($1.value) }) {
            guard entries.count > maxEntries || bytes > maxBytes else { break }
            if let removed = entries.removeValue(forKey: key) {
                bytes -= size(removed)
                evictions += 1
            }
        }
    }
    bytes = max(0, bytes)
}

nonisolated enum BiliAPIResponseCacheEpoch {
    private static let lock = OSAllocatedUnfairLock(initialState: UInt64(0))
    static var current: UInt64 { lock.withLock { $0 } }
    @discardableResult static func advance() -> UInt64 {
        lock.withLock { epoch in
            epoch &+= 1
            return epoch
        }
    }
}

nonisolated final class BiliAPIDecodedObjectCache: Sendable {
    static let shared = BiliAPIDecodedObjectCache()
    private struct Entry: Sendable {
        let baseKey: String
        let value: any Sendable
        let freshUntil, staleUntil: Date
        var lastAccessedAt: Date
    }
    private struct State: Sendable {
        var entries: [String: Entry] = [:]
        var hits = 0
        var staleHits = 0
        var stores = 0
    }
    private let maxEntries: Int
    private let state = OSAllocatedUnfairLock(initialState: State())
    init(maxEntries: Int = 160) { self.maxEntries = max(maxEntries, 16) }
    func freshValue<T: Sendable>(for key: String, as type: T.Type = T.self, now: Date = Date()) -> T? {
        lookup(for: key, as: type, allowingStale: false, now: now)
    }
    func staleValue<T: Sendable>(for key: String, as type: T.Type = T.self, now: Date = Date()) -> T? {
        lookup(for: key, as: type, allowingStale: true, now: now)
    }
    func store<T: Sendable>(
        _ value: T, for key: String, policy: BiliAPIResponseCachePolicy, now: Date = Date(),
        expectedEpoch: UInt64? = nil
    ) {
        guard policy.freshTTL > 0 else { return }
        if let expectedEpoch, self === Self.shared, expectedEpoch != BiliAPIResponseCacheEpoch.current { return }
        let compoundKey = Self.compoundKey(baseKey: key, type: T.self)
        state.withLock { s in
            s.entries[compoundKey] = Entry(
                baseKey: key, value: value, freshUntil: now.addingTimeInterval(policy.freshTTL),
                staleUntil: now.addingTimeInterval(policy.staleTTL), lastAccessedAt: now)
            s.stores += 1
            if s.entries.count > maxEntries {
                for (expiredKey, entry) in s.entries where entry.staleUntil < now { s.entries[expiredKey] = nil }
                if s.entries.count > maxEntries {
                    let overflow = s.entries.count - maxEntries
                    for victimKey in s.entries.sorted(by: { $0.value.lastAccessedAt < $1.value.lastAccessedAt })
                        .prefix(overflow).map(\.key) { s.entries[victimKey] = nil }
                }
            }
        }
    }
    func invalidate(baseKey: String) {
        state.withLock { s in
            for (k, entry) in s.entries where entry.baseKey == baseKey { s.entries[k] = nil }
        }
    }
    func invalidate(bvid: String) {
        guard !bvid.isEmpty else { return }
        state.withLock { s in
            for (k, entry) in s.entries where Self.matchesBVID(entry.baseKey, bvid: bvid) { s.entries[k] = nil }
        }
    }
    func clear() {
        state.withLock { s in
            s.entries.removeAll()
            s.hits = 0
            s.staleHits = 0
            s.stores = 0
        }
    }
    func statistics() -> (count: Int, hits: Int, staleHits: Int, stores: Int) {
        state.withLock { ($0.entries.count, $0.hits, $0.staleHits, $0.stores) }
    }
    private func lookup<T: Sendable>(for key: String, as type: T.Type, allowingStale: Bool, now: Date) -> T? {
        let compoundKey = Self.compoundKey(baseKey: key, type: type)
        return state.withLock { s -> T? in
            guard var entry = s.entries[compoundKey] else { return nil }
            guard entry.staleUntil >= now else {
                s.entries[compoundKey] = nil
                return nil
            }
            guard allowingStale || entry.freshUntil >= now else { return nil }
            guard let typed = entry.value as? T else { return nil }
            entry.lastAccessedAt = now
            s.entries[compoundKey] = entry
            if allowingStale, entry.freshUntil < now { s.staleHits += 1 } else { s.hits += 1 }
            return typed
        }
    }
    private static func compoundKey<T>(baseKey: String, type: T.Type) -> String {
        "\(baseKey)\n#T:\(ObjectIdentifier(type).hashValue)"
    }
    fileprivate static func matchesBVID(_ key: String, bvid: String) -> Bool {
        guard key.contains(bvid) else { return false }
        let requestURLString = key.firstIndex(of: "\n").map { key[..<$0] } ?? key[...]
        guard let qIndex = requestURLString.firstIndex(of: "?") else { return false }
        let queryStart = requestURLString.index(after: qIndex)
        let queryEnd = requestURLString[queryStart...].firstIndex(of: "#") ?? requestURLString.endIndex
        let query = requestURLString[queryStart..<queryEnd]
        var cursor = query.startIndex
        while cursor < query.endIndex {
            let nextAmp = query[cursor...].firstIndex(of: "&") ?? query.endIndex
            let pair = query[cursor..<nextAmp]
            if let eq = pair.firstIndex(of: "=") {
                let name = pair[..<eq]
                if name.utf8.count == 4 {
                    var i = name.utf8.startIndex
                    let b0 = name.utf8[i]; name.utf8.formIndex(after: &i)
                    let b1 = name.utf8[i]; name.utf8.formIndex(after: &i)
                    let b2 = name.utf8[i]; name.utf8.formIndex(after: &i)
                    let b3 = name.utf8[i]
                    if (b0 == 0x62 || b0 == 0x42) && (b1 == 0x76 || b1 == 0x56)
                        && (b2 == 0x69 || b2 == 0x49) && (b3 == 0x64 || b3 == 0x44)
                    {
                        let rawValue = pair[pair.index(after: eq)...]
                        if rawValue == bvid { return true }
                        if rawValue.utf8.contains(0x25),
                            let decoded = String(rawValue).removingPercentEncoding, decoded == bvid
                        {
                            return true
                        }
                    }
                }
            }
            cursor = nextAmp < query.endIndex ? query.index(after: nextAmp) : query.endIndex
        }
        return false
    }
}

nonisolated final class BiliAPIResponseDiskCache: Sendable {
    static let shared = BiliAPIResponseDiskCache()
    static let minimumPersistableFreshTTL: TimeInterval = 90
    private static let headerSize = 16
    let directoryURL: URL
    let capacityBytes: Int
    private let state: OSAllocatedUnfairLock<DiskCacheFileIndex>
    private let ioQueue: DispatchQueue
    private let directory = DiskCacheDirectory()
    init(
        directoryURL: URL = URL.cachesDirectory.appending(path: "BiliAPIResponseDiskSWR", directoryHint: .isDirectory),
        capacityBytes: Int = 32 * 1024 * 1024,
        targetQueue: DispatchQueue? = nil
    ) {
        ioQueue = DispatchQueue(label: "cc.bili.api-response-disk-swr", qos: .utility, target: targetQueue)
        self.directoryURL = directoryURL
        self.capacityBytes = max(capacityBytes, 2 * 1024 * 1024)
        state = OSAllocatedUnfairLock(initialState: DiskCacheFileIndex(capacityBytes: self.capacityBytes))
        ioQueue.async { [weak self] in self?.buildInitialIndex() }
    }
    var currentDiskUsage: Int { state.withLock(\.totalBytes) }
    static func shouldPersist(policy: BiliAPIResponseCachePolicy) -> Bool {
        policy.freshTTL >= minimumPersistableFreshTTL && policy.staleTTL >= 300
    }
    /// Synchronous read retained for legacy synchronous/test callers; production async code should use `loadAsync`.
    func load(for key: String, allowingStale: Bool, now: Date = Date()) -> BiliAPIResponseCacheHit? {
        let fileKey = Self.fileKey(for: key)
        let lookup = state.withLock { $0.touch(fileKey) }
        if lookup.indexed && !lookup.found { return nil }
        let fileURL = directoryURL.appending(path: fileKey)
        guard let raw = try? Data(contentsOf: fileURL, options: .mappedIfSafe), raw.count > Self.headerSize else {
            if lookup.found { removeInvalidFileAsync(fileKey: fileKey, now: now) }
            return nil
        }
        if !lookup.found {
            state.withLock { index in
                if !index.isIndexed, !index.touch(fileKey).found { index.record(fileKey, bytes: raw.count) }
            }
        }
        let freshUntil = Date(timeIntervalSinceReferenceDate: Self.readDouble(from: raw, offset: 0))
        let staleUntil = Date(timeIntervalSinceReferenceDate: Self.readDouble(from: raw, offset: 8))
        guard staleUntil >= now else {
            removeInvalidFileAsync(fileKey: fileKey, now: now)
            return nil
        }
        let isFresh = freshUntil >= now
        guard isFresh || allowingStale else { return nil }
        return BiliAPIResponseCacheHit(data: raw.subdata(in: Self.headerSize..<raw.count),
            freshUntil: freshUntil, staleUntil: staleUntil, isFresh: isFresh)
    }
    func loadAsync(for key: String, allowingStale: Bool, now: Date = Date()) async -> BiliAPIResponseCacheHit? {
        await withCheckedContinuation { continuation in
            ioQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: nil)
                    return
                }
                let hit = self.loadOnIOQueue(for: key, allowingStale: allowingStale, now: now)
                continuation.resume(returning: hit)
            }
        }
    }
    func store(
        _ data: Data, for key: String, policy: BiliAPIResponseCachePolicy, now: Date = Date(),
        expectedEpoch: UInt64? = nil
    ) {
        guard Self.shouldPersist(policy: policy), !data.isEmpty, data.count <= 2 * 1024 * 1024 else { return }
        if let expectedEpoch, self === Self.shared, expectedEpoch != BiliAPIResponseCacheEpoch.current { return }
        ioQueue.async { [weak self] in
            guard let self else { return }
            if let expectedEpoch, self === Self.shared, expectedEpoch != BiliAPIResponseCacheEpoch.current { return }
            let fileKey = Self.fileKey(for: key)
            var payload = Data(capacity: Self.headerSize + data.count)
            Self.appendDouble(now.addingTimeInterval(policy.freshTTL).timeIntervalSinceReferenceDate, to: &payload)
            Self.appendDouble(now.addingTimeInterval(policy.staleTTL).timeIntervalSinceReferenceDate, to: &payload)
            payload.append(data)
            let byteCount = payload.count
            do {
                try self.directory.write(payload, to: self.directoryURL.appending(path: fileKey)) {
                    self.state.withLock { $0.clear() }
                }
                let needsTrim = self.state.withLock { s -> Bool in
                    s.record(fileKey, bytes: byteCount)
                    return s.totalBytes > self.capacityBytes + 4 * 1024 * 1024
                }
                if needsTrim { self.trimOnIOQueue(targetBytes: self.capacityBytes) }
            } catch {}
        }
    }
    func clear() async {
        await withCheckedContinuation { continuation in
            ioQueue.async { [weak self] in
                self?.clearOnIOQueue()
                continuation.resume()
            }
        }
    }
    func clearSync() {
        ioQueue.sync { clearOnIOQueue() }
    }
    private func clearOnIOQueue() {
        try? FileManager.default.removeItem(at: directoryURL)
        directory.reset()
        state.withLock { $0.clear() }
    }
    private func loadOnIOQueue(for key: String, allowingStale: Bool, now: Date) -> BiliAPIResponseCacheHit? {
        let fileKey = Self.fileKey(for: key)
        let lookup = state.withLock { $0.touch(fileKey) }
        if lookup.indexed && !lookup.found { return nil }
        let fileURL = directoryURL.appending(path: fileKey)
        guard let raw = try? Data(contentsOf: fileURL, options: .mappedIfSafe), raw.count > Self.headerSize else {
            if lookup.found {
                try? FileManager.default.removeItem(at: fileURL)
                state.withLock { $0.remove(fileKey) }
            }
            return nil
        }
        if !lookup.found {
            state.withLock { index in
                if !index.isIndexed, !index.touch(fileKey).found { index.record(fileKey, bytes: raw.count) }
            }
        }
        let freshUntil = Date(timeIntervalSinceReferenceDate: Self.readDouble(from: raw, offset: 0))
        let staleUntil = Date(timeIntervalSinceReferenceDate: Self.readDouble(from: raw, offset: 8))
        guard staleUntil >= now else {
            try? FileManager.default.removeItem(at: fileURL)
            state.withLock { $0.remove(fileKey) }
            return nil
        }
        let isFresh = freshUntil >= now
        guard isFresh || allowingStale else { return nil }
        return BiliAPIResponseCacheHit(data: raw.subdata(in: Self.headerSize..<raw.count),
            freshUntil: freshUntil, staleUntil: staleUntil, isFresh: isFresh)
    }
    func waitForPendingWrites() async {
        await withCheckedContinuation { continuation in ioQueue.async { continuation.resume() } }
    }
    private func removeInvalidFileAsync(fileKey: String, now: Date) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            // A queued store may have replaced the file since the synchronous read.
            let url = self.directoryURL.appending(path: fileKey)
            do {
                let current = try Data(contentsOf: url, options: .mappedIfSafe)
                if current.count > Self.headerSize,
                   Self.readDouble(from: current, offset: 8) >= now.timeIntervalSinceReferenceDate {
                    return
                }
                try FileManager.default.removeItem(at: url)
            } catch CocoaError.fileReadNoSuchFile {
                // The system may purge files from the caches directory.
            } catch {
                return
            }
            self.state.withLock { $0.remove(fileKey) }
        }
    }
    private func buildInitialIndex() {
        let files = DiskCacheFileIndex.scan(directoryURL)
        let needsTrim = state.withLock { s in
            s.mergeScannedFiles(files)
            return s.totalBytes > capacityBytes + 4 * 1024 * 1024
        }
        if needsTrim { trimOnIOQueue(targetBytes: capacityBytes) }
    }
    private func trimOnIOQueue(targetBytes: Int) {
        let victims = state.withLock { $0.evict(to: targetBytes) }
        for key in victims { try? FileManager.default.removeItem(at: directoryURL.appending(path: key)) }
    }
    private static func fileKey(for key: String) -> String {
        BiliFastHexEncoder.sha256LowercaseHex(key, prefixBytes: 16)
    }
    private static func appendDouble(_ value: Double, to data: inout Data) {
        var bits = value.bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
    }
    private static func readDouble(from data: Data, offset: Int) -> Double {
        var bits: UInt64 = 0
        _ = withUnsafeMutableBytes(of: &bits) { data.copyBytes(to: $0, from: offset..<(offset + 8)) }
        return Double(bitPattern: UInt64(littleEndian: bits))
    }
}

actor BiliAPIResponseMemoryCache {
    static let shared = BiliAPIResponseMemoryCache()
    private struct Entry {
        let data: Data
        let freshUntil, staleUntil: Date
        var lastAccessedAt: Date
    }
    private let maxEntries = 128
    private let maxBytes = 8 * 1024 * 1024
    private var entries: [String: Entry] = [:]
    private var estimatedBytes = 0, hits = 0, staleHits = 0, misses = 0, stores = 0, evictions = 0
    func freshEntry(for key: String, now: Date = Date()) -> BiliAPIResponseCacheHit? {
        lookup(for: key, allowingStale: false, now: now)
    }
    func freshData(for key: String, now: Date = Date()) -> Data? { freshEntry(for: key, now: now)?.data }
    func staleData(for key: String, now: Date = Date()) -> Data? { lookup(for: key, allowingStale: true, now: now)?.data }
    func store(
        _ data: Data, for key: String, policy: BiliAPIResponseCachePolicy, now: Date = Date(),
        expectedEpoch: UInt64? = nil
    ) {
        guard policy.freshTTL > 0, !data.isEmpty, data.count <= maxBytes / 2 else { return }
        if let expectedEpoch, self === Self.shared, expectedEpoch != BiliAPIResponseCacheEpoch.current { return }
        if self === Self.shared { BiliAPIDecodedObjectCache.shared.invalidate(baseKey: key) }
        if let existing = entries[key] { estimatedBytes -= existing.data.count }
        stores += 1
        entries[key] = Entry(data: data, freshUntil: now.addingTimeInterval(policy.freshTTL),
            staleUntil: now.addingTimeInterval(policy.staleTTL), lastAccessedAt: now)
        estimatedBytes += data.count
        trimIfNeeded(now: now)
        ResourceCacheAutoTrim.schedule()
    }
    func clearMemoryOnly() {
        evictions += entries.count
        entries.removeAll()
        estimatedBytes = 0
        if self === Self.shared {
            BiliAPIDecodedObjectCache.shared.clear()
            BiliCommentFirstPageCache.shared.clear()
        }
    }
    func clear() async {
        if self === Self.shared { BiliAPIResponseCacheEpoch.advance() }
        entries.removeAll()
        estimatedBytes = 0
        hits = 0
        staleHits = 0
        misses = 0
        stores = 0
        evictions = 0
        if self === Self.shared {
            BiliAPIDecodedObjectCache.shared.clear()
            BiliCommentFirstPageCache.shared.clear()
            await BiliAPIResponseDiskCache.shared.clear()
        }
    }
    func invalidate(bvid: String) {
        guard !bvid.isEmpty else { return }
        if self === Self.shared { BiliAPIDecodedObjectCache.shared.invalidate(bvid: bvid) }
        let removedKeys = entries.keys.filter { BiliAPIDecodedObjectCache.matchesBVID($0, bvid: bvid) }
        for key in removedKeys {
            guard let entry = entries.removeValue(forKey: key) else { continue }
            estimatedBytes -= entry.data.count
            evictions += 1
        }
        estimatedBytes = max(0, estimatedBytes)
    }
    func statistics(now: Date = Date()) -> BiliAPIResponseMemoryCacheStatistics {
        trimIfNeeded(now: now)
        var freshCount = 0, staleCount = 0
        for entry in entries.values {
            if entry.freshUntil >= now { freshCount += 1 } else if entry.staleUntil >= now { staleCount += 1 }
        }
        return BiliAPIResponseMemoryCacheStatistics(count: entries.count, estimatedBytes: estimatedBytes,
            byteCapacity: maxBytes, freshCount: freshCount, staleCount: staleCount, hits: hits, staleHits: staleHits,
            misses: misses, stores: stores, evictions: evictions)
    }
    private func lookup(for key: String, allowingStale: Bool, now: Date) -> BiliAPIResponseCacheHit? {
        guard var entry = entries[key] else {
            misses += 1
            return nil
        }
        guard entry.staleUntil >= now else {
            estimatedBytes = max(0, estimatedBytes - entry.data.count)
            entries[key] = nil
            misses += 1
            evictions += 1
            return nil
        }
        guard allowingStale || entry.freshUntil >= now else {
            misses += 1
            return nil
        }
        entry.lastAccessedAt = now
        entries[key] = entry
        if allowingStale, entry.freshUntil < now { staleHits += 1 } else { hits += 1 }
        return BiliAPIResponseCacheHit(data: entry.data, freshUntil: entry.freshUntil,
            staleUntil: entry.staleUntil, isFresh: entry.freshUntil >= now)
    }
    private func trimIfNeeded(now: Date) {
        trimBudgetedEntries(
            &entries, bytes: &estimatedBytes, evictions: &evictions, maxEntries: maxEntries, maxBytes: maxBytes,
            isExpired: { $0.staleUntil < now }, lastAccessedAt: \.lastAccessedAt, size: { $0.data.count })
    }
}

nonisolated struct ProgressiveMediaCacheKey: Hashable, Sendable {
    let url, rangeHeader: String
}

nonisolated struct ProgressiveMediaCacheResponse: Sendable {
    let data: Data
    let contentLength: Int64
    let mimeType: String?
    let isByteRangeAccessSupported: Bool
}

nonisolated struct ProgressiveMediaCacheStatistics: Sendable {
    let entryCount, estimatedBytes, byteCapacity, hits, misses, stores, evictions: Int
}

actor ProgressiveMediaSegmentCache {
    static let shared = ProgressiveMediaSegmentCache()
    private struct Entry {
        let response: ProgressiveMediaCacheResponse
        let bytes: Int
        let storedAt: Date
        var lastAccessedAt: Date
    }
    private let byteCapacity, itemLimit, maxEntryBytes: Int
    private let ttl: TimeInterval
    private var entries: [ProgressiveMediaCacheKey: Entry] = [:]
    private var estimatedBytes = 0, hits = 0, misses = 0, stores = 0, evictions = 0
    init(byteCapacity: Int = 24 * 1024 * 1024, itemLimit: Int = 96, maxEntryBytes: Int = 2 * 1024 * 1024,
        ttl: TimeInterval = 15 * 60) {
        self.byteCapacity = byteCapacity
        self.itemLimit = itemLimit
        self.maxEntryBytes = maxEntryBytes
        self.ttl = ttl
    }
    func response(for key: ProgressiveMediaCacheKey) -> ProgressiveMediaCacheResponse? {
        trimExpired()
        guard var entry = entries[key] else {
            misses += 1
            return nil
        }
        entry.lastAccessedAt = Date()
        entries[key] = entry
        hits += 1
        return entry.response
    }
    func store(_ response: ProgressiveMediaCacheResponse, for key: ProgressiveMediaCacheKey) {
        let bytes = response.data.count
        guard bytes > 0, bytes <= maxEntryBytes else { return }
        if let existing = entries[key] { estimatedBytes -= existing.bytes }
        let now = Date()
        entries[key] = Entry(response: response, bytes: bytes, storedAt: now, lastAccessedAt: now)
        estimatedBytes += bytes
        stores += 1
        trimIfNeeded()
        ResourceCacheAutoTrim.schedule()
    }
    func clear() {
        evictions += entries.count
        entries.removeAll()
        estimatedBytes = 0
    }
    func invalidate(urls: Set<String>) {
        guard !urls.isEmpty else { return }
        for key in entries.keys.filter({ urls.contains($0.url) }) {
            if let entry = entries.removeValue(forKey: key) {
                estimatedBytes -= entry.bytes
                evictions += 1
            }
        }
        estimatedBytes = max(0, estimatedBytes)
    }
    func statistics() -> ProgressiveMediaCacheStatistics {
        trimExpired()
        return ProgressiveMediaCacheStatistics(entryCount: entries.count, estimatedBytes: estimatedBytes,
            byteCapacity: byteCapacity, hits: hits, misses: misses, stores: stores, evictions: evictions)
    }
    private func trimExpired(now: Date = Date()) {
        trimBudgetedEntries(
            &entries, bytes: &estimatedBytes, evictions: &evictions, maxEntries: .max, maxBytes: .max,
            isExpired: { now.timeIntervalSince($0.storedAt) >= ttl }, lastAccessedAt: \.lastAccessedAt, size: \.bytes)
    }
    private func trimIfNeeded() {
        let now = Date()
        trimBudgetedEntries(
            &entries, bytes: &estimatedBytes, evictions: &evictions, maxEntries: itemLimit, maxBytes: byteCapacity,
            isExpired: { now.timeIntervalSince($0.storedAt) >= ttl }, lastAccessedAt: \.lastAccessedAt, size: \.bytes)
    }
}

nonisolated struct RemoteImageCacheStatistics: Sendable {
    let memoryEntryCount, inFlightCount, memoryCostLimit, diskUsage, diskCapacity, hits, misses, stores, evictions: Int
    let inFlightReuseCount, loadTaskCount: Int
}

nonisolated struct RemoteImageDisplayCacheStatistics: Sendable {
    let hits, misses: Int
}

nonisolated struct DanmakuSegmentCacheKey: Hashable, Sendable {
    let cid, segmentIndex: Int
}

nonisolated struct TimedResourceCacheStatistics: Sendable {
    let danmakuSegmentCount, estimatedBytes, byteCapacity, hits, misses, evictions: Int
}

actor DanmakuResourceCache {
    static let shared = DanmakuResourceCache()
    private struct DanmakuEntry {
        let items: [DanmakuItem]
        let bytes: Int
        let storedAt: Date
        var lastAccessedAt: Date
    }
    private let ttl: TimeInterval
    private let danmakuLimit, byteCapacity: Int
    private var danmakuSegments: [DanmakuSegmentCacheKey: DanmakuEntry] = [:]
    private var inFlightSegments: [DanmakuSegmentCacheKey: Task<DanmakuSegmentFetchResult, Error>] = [:]
    private var closedByOwnerCIDs: Set<Int> = []
    private var estimatedBytes = 0, hits = 0, misses = 0, evictions = 0, inFlightCoalesceCount = 0
    init(ttl: TimeInterval = 30 * 60, danmakuLimit: Int = 24, byteCapacity: Int = 3 * 1024 * 1024) {
        self.ttl = ttl
        self.danmakuLimit = danmakuLimit
        self.byteCapacity = byteCapacity
    }
    func hasCachedDanmaku(for cid: Int, segmentIndex: Int = 1) -> Bool {
        trimExpired()
        return danmakuSegments[DanmakuSegmentCacheKey(cid: cid, segmentIndex: segmentIndex)] != nil
    }
    func coalescedFetchSegment(
        cid: Int, segmentIndex: Int, loader: @escaping @Sendable () async throws -> DanmakuSegmentFetchResult
    ) async throws -> DanmakuSegmentFetchResult {
        if let cached = danmaku(for: cid, segmentIndex: segmentIndex) {
            return DanmakuSegmentFetchResult(items: cached, isClosedByOwner: isDanmakuClosedByOwner(for: cid))
        }
        let key = DanmakuSegmentCacheKey(cid: cid, segmentIndex: segmentIndex)
        if let existing = inFlightSegments[key] {
            inFlightCoalesceCount += 1
            return try await existing.value
        }
        let task = Task<DanmakuSegmentFetchResult, Error>(priority: .utility) {
            try await loader()
        }
        inFlightSegments[key] = task
        defer {
            if inFlightSegments[key] == task { inFlightSegments[key] = nil }
        }
        return try await task.value
    }
    func inFlightCoalescedCount() -> Int { inFlightCoalesceCount }
    func danmaku(for cid: Int, segmentIndex: Int = 1) -> [DanmakuItem]? {
        trimExpired()
        let key = DanmakuSegmentCacheKey(cid: cid, segmentIndex: segmentIndex)
        guard var entry = danmakuSegments[key] else {
            misses += 1
            return nil
        }
        entry.lastAccessedAt = Date()
        danmakuSegments[key] = entry
        hits += 1
        return entry.items
    }
    func storeDanmaku(_ items: [DanmakuItem], for cid: Int, segmentIndex: Int = 1) {
        let key = DanmakuSegmentCacheKey(cid: cid, segmentIndex: segmentIndex)
        let bytes = items.reduce(0) { $0 + $1.text.utf8.count + 48 }
        if let existing = danmakuSegments[key] { estimatedBytes -= existing.bytes }
        let now = Date()
        danmakuSegments[key] = DanmakuEntry(items: items, bytes: bytes, storedAt: now, lastAccessedAt: now)
        estimatedBytes += bytes
        trimIfNeeded()
        ResourceCacheAutoTrim.schedule()
    }
    func isDanmakuClosedByOwner(for cid: Int) -> Bool { closedByOwnerCIDs.contains(cid) }
    func storeDanmakuClosedByOwner(_ isClosed: Bool, for cid: Int) {
        if isClosed { closedByOwnerCIDs.insert(cid) } else { closedByOwnerCIDs.remove(cid) }
    }
    func appendDanmaku(_ item: DanmakuItem, for cid: Int, segmentIndex: Int = 1) {
        let key = DanmakuSegmentCacheKey(cid: cid, segmentIndex: segmentIndex)
        guard let existing = danmakuSegments[key], !existing.items.contains(where: { $0.id == item.id }) else { return }
        storeDanmaku(existing.items + [item], for: cid, segmentIndex: segmentIndex)
    }
    func evictMemoryForPressure() {
        evictions += danmakuSegments.count
        danmakuSegments.removeAll(keepingCapacity: false)
        estimatedBytes = 0
    }
    func clear() {
        evictions += danmakuSegments.count
        danmakuSegments.removeAll()
        for task in inFlightSegments.values { task.cancel() }
        inFlightSegments.removeAll()
        closedByOwnerCIDs.removeAll()
        estimatedBytes = 0
        inFlightCoalesceCount = 0
    }
    func statistics() -> TimedResourceCacheStatistics {
        trimExpired()
        return TimedResourceCacheStatistics(danmakuSegmentCount: danmakuSegments.count, estimatedBytes: estimatedBytes,
            byteCapacity: byteCapacity, hits: hits, misses: misses, evictions: evictions)
    }
    private func trimExpired(now: Date = Date()) {
        trimBudgetedEntries(
            &danmakuSegments, bytes: &estimatedBytes, evictions: &evictions, maxEntries: .max, maxBytes: .max,
            isExpired: { now.timeIntervalSince($0.storedAt) >= ttl }, lastAccessedAt: \.lastAccessedAt, size: \.bytes)
    }
    private func trimIfNeeded() {
        let now = Date()
        trimBudgetedEntries(
            &danmakuSegments, bytes: &estimatedBytes, evictions: &evictions, maxEntries: danmakuLimit,
            maxBytes: byteCapacity, isExpired: { now.timeIntervalSince($0.storedAt) >= ttl },
            lastAccessedAt: \.lastAccessedAt, size: \.bytes)
    }
}

nonisolated final class BiliCommentFirstPageCache: Sendable {
    static let shared = BiliCommentFirstPageCache()
    struct Viewer: Hashable, Sendable {
        let playbackMID, interactionMID: Int?
        let playbackVersion, interactionVersion: Int
        let guest: Bool

        @MainActor static func current(for api: BiliAPIClient) -> Self {
            let session = api.sessionStore
            let multiple = api.libraryStore.multiAccountEnabled
            let main = session.mainAccountMID
            return Self(
                playbackMID: multiple ? session.playbackAccountMID ?? main : main,
                interactionMID: multiple ? session.interactionAccountMID ?? main : main,
                playbackVersion: multiple ? session.playbackAccountCredentialVersion : session.playbackCredentialVersion,
                interactionVersion: multiple ? session.interactionAccountCredentialVersion : session.playbackCredentialVersion,
                guest: api.libraryStore.guestModeEnabled)
        }
    }
    private struct Key: Hashable, Sendable {
        let oid: String
        let type: Int
        let sort: CommentSort
        let viewer: Viewer
    }
    private struct Entry: Sendable {
        let page: CommentPage
        let storedAt: TimeInterval
        var lastAccessedAt: TimeInterval
    }
    private let ttl: TimeInterval
    private let maxEntries: Int
    private let lock = OSAllocatedUnfairLock<[Key: Entry]>(initialState: [:])
    init(ttl: TimeInterval = 90, maxEntries: Int = 64) {
        self.ttl = ttl
        self.maxEntries = maxEntries
    }
    func page(oid: String, type: Int, sort: CommentSort, viewer: Viewer,
        now: TimeInterval = CFAbsoluteTimeGetCurrent()) -> CommentPage? {
        let cacheKey = Key(oid: oid, type: type, sort: sort, viewer: viewer)
        return lock.withLock { entries in
            guard var entry = entries[cacheKey] else { return nil }
            guard now - entry.storedAt <= ttl else {
                entries.removeValue(forKey: cacheKey)
                return nil
            }
            entry.lastAccessedAt = now
            entries[cacheKey] = entry
            return entry.page
        }
    }
    func store(_ page: CommentPage, oid: String, type: Int, sort: CommentSort, viewer: Viewer,
        now: TimeInterval = CFAbsoluteTimeGetCurrent()) {
        let cacheKey = Key(oid: oid, type: type, sort: sort, viewer: viewer)
        lock.withLock { entries in
            entries[cacheKey] = Entry(page: page, storedAt: now, lastAccessedAt: now)
            if entries.count > maxEntries {
                for (expiredKey, entry) in entries where now - entry.storedAt > ttl {
                    entries.removeValue(forKey: expiredKey)
                }
                if entries.count > maxEntries {
                    let overflow = entries.count - maxEntries
                    for victim in entries.sorted(by: { $0.value.lastAccessedAt < $1.value.lastAccessedAt }).prefix(overflow) {
                        entries.removeValue(forKey: victim.key)
                    }
                }
            }
        }
    }
    func invalidate(oid: String, type: Int) {
        lock.withLock { entries in
            for key in entries.keys where key.oid == oid && key.type == type { entries.removeValue(forKey: key) }
        }
    }
    func clear() { lock.withLock { $0.removeAll() } }
    var count: Int { lock.withLock(\.count) }
}
