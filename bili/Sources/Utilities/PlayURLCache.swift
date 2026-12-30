import Foundation

nonisolated struct PlayURLCacheKey: Hashable, Sendable {
    let bvid: String
    let cid, requestedQuality: Int
    let audioLanguage, fnval, fnver, platform: String
}

nonisolated struct PlayURLCacheLoginScope: Hashable, Sendable {
    let isLoggedIn: Bool
    let userMID: Int?
    let guestModeEnabled: Bool
    let credentialVersion: Int
    let anonymous1080PEnabled: Bool
    init(
        isLoggedIn: Bool, userMID: Int?, guestModeEnabled: Bool, credentialVersion: Int = 0,
        anonymous1080PEnabled: Bool = true
    ) {
        self.isLoggedIn = isLoggedIn
        self.userMID = userMID
        self.guestModeEnabled = guestModeEnabled
        self.credentialVersion = credentialVersion
        self.anonymous1080PEnabled = anonymous1080PEnabled
    }
}

nonisolated struct PlayURLCacheStatistics: Sendable {
    let count, capacity, hits, misses, stores, evictions, invalidations: Int
}

extension PlayURLData {
    nonisolated var playbackMediaURLStrings: Set<String> {
        var urls = Set<String>()
        func append(_ value: String?) {
            if let value, URL(string: value) != nil { urls.insert(value) }
        }
        durl?.forEach {
            append($0.url)
            $0.backupURL?.forEach(append)
        }
        dash?.video?.forEach {
            append($0.baseURL)
            $0.backupURL?.forEach(append)
        }
        dash?.audio?.forEach {
            append($0.baseURL)
            $0.backupURL?.forEach(append)
        }
        return urls
    }
}

nonisolated enum PlayURLMediaExpiration {
    static let safetyMargin: TimeInterval = 90
    static let minimumReusableLifetime: TimeInterval = 15
    static func expirationDate(for data: PlayURLData, storedAt: Date, fallbackTTL: TimeInterval) -> Date {
        let fallbackExpiration = storedAt.addingTimeInterval(fallbackTTL)
        guard let mediaExpiration = earliestMediaURLExpirationDate(in: data) else { return fallbackExpiration }
        return min(fallbackExpiration, mediaExpiration.addingTimeInterval(-safetyMargin))
    }
    static func usesMediaURLExpiration(for data: PlayURLData) -> Bool {
        earliestMediaURLExpirationDate(in: data) != nil
    }
    static func isReusable(expirationDate: Date, now: Date = Date()) -> Bool {
        expirationDate.timeIntervalSince(now) > minimumReusableLifetime
    }
    private static func earliestMediaURLExpirationDate(in data: PlayURLData) -> Date? {
        var earliest: TimeInterval?
        for urlString in data.playbackMediaURLStrings {
            guard let ts = expirationTimestamp(in: urlString) else { continue }
            if let current = earliest {
                if ts < current { earliest = ts }
            } else {
                earliest = ts
            }
        }
        return earliest.map(Date.init(timeIntervalSince1970:))
    }
    private static func expirationTimestamp(in urlString: String) -> TimeInterval? {
        guard let qIndex = urlString.firstIndex(of: "?") else { return nil }
        let queryStart = urlString.index(after: qIndex)
        let queryEnd = urlString[queryStart...].firstIndex(of: "#") ?? urlString.endIndex
        let query = urlString[queryStart..<queryEnd]
        var cursor = query.startIndex
        while cursor < query.endIndex {
            let nextAmp = query[cursor...].firstIndex(of: "&") ?? query.endIndex
            let pair = query[cursor..<nextAmp]
            if let eq = pair.firstIndex(of: "=") {
                let rawKey = pair[..<eq]
                let allowsHex: Bool
                let isMatch: Bool
                if asciiEqualsLowercase(rawKey, "deadline") || asciiEqualsLowercase(rawKey, "expires")
                    || asciiEqualsLowercase(rawKey, "expire") || asciiEqualsLowercase(rawKey, "expiration")
                {
                    isMatch = true
                    allowsHex = false
                } else if asciiEqualsLowercase(rawKey, "wstime") {
                    isMatch = true
                    allowsHex = true
                } else {
                    isMatch = false
                    allowsHex = false
                }
                if isMatch {
                    let value = pair[pair.index(after: eq)...]
                    if let ts = timestamp(from: value, allowsHex: allowsHex) { return ts }
                }
            }
            cursor = nextAmp < query.endIndex ? query.index(after: nextAmp) : query.endIndex
        }
        return nil
    }
    @inline(__always) private static func asciiEqualsLowercase(_ lhs: Substring, _ target: StaticString) -> Bool {
        let utf8 = lhs.utf8
        guard utf8.count == target.utf8CodeUnitCount else { return false }
        var idx = utf8.startIndex
        return target.withUTF8Buffer { targetBytes in
            for t in targetBytes {
                var b = utf8[idx]
                if b >= 0x41 && b <= 0x5A { b &+= 32 }
                if b != t { return false }
                utf8.formIndex(after: &idx)
            }
            return true
        }
    }
    private static func timestamp(from rawValue: Substring, allowsHex: Bool) -> TimeInterval? {
        var s = rawValue.startIndex
        var e = rawValue.endIndex
        while s < e && (rawValue[s] == " " || rawValue[s] == "\t") { s = rawValue.index(after: s) }
        while e > s {
            let p = rawValue.index(before: e)
            if rawValue[p] == " " || rawValue[p] == "\t" { e = p } else { break }
        }
        guard s < e else { return nil }
        let trimmed = rawValue[s..<e]
        guard let intVal = (allowsHex ? Int64(trimmed, radix: 16) : nil) ?? Int64(trimmed) else { return nil }
        let seconds = intVal > 10_000_000_000 ? TimeInterval(intVal) / 1000 : TimeInterval(intVal)
        return (seconds > 1_500_000_000 && seconds < 4_102_444_800) ? seconds : nil
    }
}

actor PlayURLCache {
    static let shared = PlayURLCache()
    private struct Entry {
        let data: PlayURLData
        let scope: PlayURLCacheLoginScope
        let storedAt, expiresAt: Date
        let usesMediaURLExpiration: Bool
        var lastAccessedAt: Date
    }
    private let capacity: Int
    private let ttl: TimeInterval
    private var entries: [PlayURLCacheKey: Entry] = [:]
    private var hits = 0, misses = 0, stores = 0, evictions = 0, invalidations = 0
    init(capacity: Int = 80, ttl: TimeInterval = 10 * 60) {
        self.capacity = capacity
        self.ttl = ttl
    }
    func value(for key: PlayURLCacheKey, scope: PlayURLCacheLoginScope, requiredQuality: Int? = nil,
        allowsVerifiedLowerQualityFallback: Bool = false) -> PlayURLData? {
        trimExpired()
        let now = Date()
        guard var entry = entries[key] else {
            misses += 1
            return nil
        }
        guard entry.scope == scope, now < entry.expiresAt,
            !entry.usesMediaURLExpiration || PlayURLMediaExpiration.isReusable(expirationDate: entry.expiresAt,
                now: now)
        else {
            entries[key] = nil
            misses += 1
            return nil
        }
        if let requiredQuality, !entry.data.hasPlayableMediaQuality(requiredQuality) {
            guard allowsVerifiedLowerQualityFallback, entry.data.hasPlayableStreamPayload,
                !entry.data.shouldRefetchForPreferredQuality(requiredQuality)
            else {
                misses += 1
                return nil
            }
        }
        entry.lastAccessedAt = now
        entries[key] = entry
        hits += 1
        return entry.data
    }
    func contains(_ key: PlayURLCacheKey, scope: PlayURLCacheLoginScope, requiredQuality: Int? = nil,
        allowsVerifiedLowerQualityFallback: Bool = false) -> Bool {
        value(for: key, scope: scope, requiredQuality: requiredQuality,
            allowsVerifiedLowerQualityFallback: allowsVerifiedLowerQualityFallback) != nil
    }
    func store(_ data: PlayURLData, for key: PlayURLCacheKey, scope: PlayURLCacheLoginScope) {
        guard scope.isLoggedIn, !scope.guestModeEnabled, data.hasPlayableStreamPayload,
            data.code == nil || data.code == 0,
            !(data.quality.map { $0 <= 0 } == true && data.highestPlayableQuality <= 0)
        else { return }
        let now = Date()
        let expiresAt = PlayURLMediaExpiration.expirationDate(for: data, storedAt: now, fallbackTTL: ttl)
        let usesMediaExpiration = PlayURLMediaExpiration.usesMediaURLExpiration(for: data)
        guard !usesMediaExpiration || PlayURLMediaExpiration.isReusable(expirationDate: expiresAt, now: now) else {
            return
        }
        entries[key] = Entry(data: data, scope: scope, storedAt: now, expiresAt: expiresAt,
            usesMediaURLExpiration: usesMediaExpiration, lastAccessedAt: now)
        stores += 1
        trimIfNeeded()
    }
    func playableFallback(bvid: String, cid: Int, platform: String? = nil, scope: PlayURLCacheLoginScope)
        -> PlayURLData? {
        trimExpired()
        let candidates = entries.filter { key, entry in
            key.bvid == bvid && key.cid == cid && (platform == nil || key.platform == platform) && entry.scope == scope
                && entry.data.hasPlayableStreamPayload
        }.sorted { lhs, rhs in
            lhs.value.data.highestPlayableQuality == rhs.value.data.highestPlayableQuality
                ? lhs.value.lastAccessedAt > rhs.value.lastAccessedAt
                : lhs.value.data.highestPlayableQuality > rhs.value.data.highestPlayableQuality
        }
        guard let candidate = candidates.first else {
            misses += 1
            return nil
        }
        var entry = candidate.value
        entry.lastAccessedAt = Date()
        entries[candidate.key] = entry
        hits += 1
        return entry.data
    }
    func invalidate(bvid: String) {
        let oldCount = entries.count
        entries = entries.filter { $0.key.bvid != bvid }
        invalidations += max(0, oldCount - entries.count)
    }
    func mediaURLs(for bvid: String) -> Set<String> {
        entries.reduce(into: Set<String>()) { result, pair in
            if pair.key.bvid == bvid { result.formUnion(pair.value.data.playbackMediaURLStrings) }
        }
    }
    func invalidateForLoginStateChange() {
        invalidations += entries.count
        entries.removeAll()
    }
    func clearMemoryCache() {
        evictions += entries.count
        entries.removeAll()
    }
    func statistics() -> PlayURLCacheStatistics {
        trimExpired()
        return PlayURLCacheStatistics(count: entries.count, capacity: capacity, hits: hits, misses: misses,
            stores: stores, evictions: evictions, invalidations: invalidations)
    }
    private func trimExpired(now: Date = Date()) {
        let oldCount = entries.count
        entries = entries.filter {
            now < $0.value.expiresAt && (!$0.value.usesMediaURLExpiration
                    || PlayURLMediaExpiration.isReusable(expirationDate: $0.value.expiresAt, now: now))
        }
        evictions += max(0, oldCount - entries.count)
    }
    private func trimIfNeeded() {
        trimExpired()
        guard entries.count > capacity else { return }
        let keptKeys = Set(entries.sorted { $0.value.lastAccessedAt > $1.value.lastAccessedAt }.prefix(capacity).map(
            \.key))
        let oldCount = entries.count
        entries = entries.filter { keptKeys.contains($0.key) }
        evictions += max(0, oldCount - entries.count)
    }
}
