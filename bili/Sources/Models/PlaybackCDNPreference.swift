import Foundation

enum PlaybackCDNProbeRefreshPolicy: String, CaseIterable, Identifiable, Codable, Sendable {
    case interval, appLaunch
    nonisolated var id: String { rawValue }
    nonisolated var title: String { self == .interval ? "按间隔自动测速" : "每次打开 App 自动测速" }
    nonisolated var detail: String {
        self == .interval ? "测速结果过期后自动刷新，可自定义间隔。" : "App 启动或回到前台时自动刷新 CDN 参考；没有真实播放地址时不会更新推荐。"
    }
}

enum PlaybackStreamSourcePreference: String, CaseIterable, Identifiable, Codable, Sendable {
    case web, app
    nonisolated var id: String { rawValue }
    nonisolated var title: String { self == .web ? "网页端" : "App 端" }
    nonisolated var detail: String { self == .web ? "使用网页播放接口参数，兼容性最好。" : "使用移动端播放参数和移动端 User-Agent 请求播放源。" }
    nonisolated var playURLPlatform: String { self == .web ? "pc" : "iphone" }
    nonisolated var cachePlatform: String { self == .web ? "web-pc" : "app-iphone" }
}

enum HomeRecommendFeedSourcePreference: String, CaseIterable, Identifiable, Codable, Sendable {
    case web, app
    nonisolated var id: String { rawValue }
    nonisolated var title: String { self == .web ? "网页端" : "App 端" }
    nonisolated var detail: String { self == .web ? "使用网页推荐接口，稳定且兼容性最好。" : "使用移动端推荐接口，更接近官方 App 推荐流。" }
}

enum PlaybackNetworkAddressFamily: String, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case ipv4, ipv6
    nonisolated var id: String { rawValue }
    nonisolated var title: String { self == .ipv4 ? "IPv4" : "IPv6" }
}

enum PlaybackNetworkAddressFamilyPreference: String, CaseIterable, Identifiable, Codable, Sendable {
    case automatic, ipv4Only, ipv6Only
    nonisolated var id: String { rawValue }
    nonisolated var title: String {
        switch self {
        case .automatic: "自动"
        case .ipv4Only: "仅 IPv4"
        case .ipv6Only: "仅 IPv6"
        }
    }
    nonisolated var detail: String {
        switch self {
        case .automatic: "由系统网络栈自动选择可用协议族。"
        case .ipv4Only: "CDN 测速只选择支持 IPv4 的线路，适合 IPv4-only 设备。"
        case .ipv6Only: "CDN 测速只选择支持 IPv6 的线路，适合 IPv6 网络环境。"
        }
    }
    nonisolated var requiredFamily: PlaybackNetworkAddressFamily? {
        switch self {
        case .automatic: nil
        case .ipv4Only: .ipv4
        case .ipv6Only: .ipv6
        }
    }
}

struct PlaybackURLPreferenceSnapshot: Identifiable, Equatable, Sendable {
    let id, host, networkKey, networkTitle: String
    let averageMilliseconds, averageKilobytesPerSecond, successCount, failureCount: Int
    let lastUpdatedAt: Date
    let rankScore: Double
    nonisolated var attemptCount: Int { successCount + failureCount }
    nonisolated var failureRatePercent: Int {
        attemptCount > 0 ? Int((Double(failureCount) / Double(attemptCount) * 100).rounded()) : 0
    }
}

enum PlaybackCDNGroup: String, CaseIterable, Identifiable, Sendable {
    case smart, domestic, overseas, custom
    nonisolated var id: String { rawValue }
    nonisolated var title: String {
        switch self {
        case .smart: "智能与默认"
        case .domestic: "国内主流线路"
        case .overseas: "海外与跨境线路"
        case .custom: "自定义线路"
        }
    }
    nonisolated var footer: String {
        switch self {
        case .smart: "自动选择与备用 URL 均会自动避开 PCDN / MCDN 节点；基础 URL 保留接口原始顺序。"
        case .domestic: "建议优先在国内常用镜像中测速选线；末尾的 b / 08ct 线路适合主线路拥堵时作为备选。"
        case .overseas: "适合海外或跨境网络。Akamai 线路会原样保留接口下发的签名链接，不会跨 Host 改写。"
        case .custom: "仅替换可安全改写的媒体播放域名，不会修改接口域名。"
        }
    }
}

enum PlaybackCDNPreference: String, CaseIterable, Identifiable, Codable, Sendable {
    case automatic, baseURL, backupURL, custom
    case ali, alib, alio1, cos, cosb, coso1, hw, hwb, hwo1, hw08c, hw08h, hw08ct, tfHW, tfTX
    case akamai, aliov, cosov, hwov, hkBCache
    nonisolated static let customHostStorageKey = "cc.bili.playback.customCDNHost.v1"
    nonisolated private static let hostSpecs: [Self: (title: String, host: String, group: PlaybackCDNGroup)] = [
        .ali: ("阿里云 ali", "upos-sz-mirrorali.bilivideo.com", .domestic),
        .alib: ("阿里云 alib", "upos-sz-mirroralib.bilivideo.com", .domestic),
        .alio1: ("阿里云 alio1", "upos-sz-mirroralio1.bilivideo.com", .domestic),
        .cos: ("腾讯云 cos", "upos-sz-mirrorcos.bilivideo.com", .domestic),
        .cosb: ("腾讯云 cosb", "upos-sz-mirrorcosb.bilivideo.com", .domestic),
        .coso1: ("腾讯云 coso1", "upos-sz-mirrorcoso1.bilivideo.com", .domestic),
        .hw: ("华为云 hw", "upos-sz-mirrorhw.bilivideo.com", .domestic),
        .hwb: ("华为云 hwb", "upos-sz-mirrorhwb.bilivideo.com", .domestic),
        .hwo1: ("华为云 hwo1", "upos-sz-mirrorhwo1.bilivideo.com", .domestic),
        .hw08c: ("华为云 08c", "upos-sz-mirror08c.bilivideo.com", .domestic),
        .hw08h: ("华为云 08h", "upos-sz-mirror08h.bilivideo.com", .domestic),
        .hw08ct: ("华为云 08ct", "upos-sz-mirror08ct.bilivideo.com", .domestic),
        .tfHW: ("华为云 tf_hw", "upos-tf-all-hw.bilivideo.com", .domestic),
        .tfTX: ("腾讯云 tf_tx", "upos-tf-all-tx.bilivideo.com", .domestic),
        .akamai: ("Akamai 海外", "upos-hz-mirrorakam.akamaized.net", .overseas),
        .aliov: ("阿里云海外 aliov", "upos-sz-mirroraliov.bilivideo.com", .overseas),
        .cosov: ("腾讯云海外 cosov", "upos-sz-mirrorcosov.bilivideo.com", .overseas),
        .hwov: ("华为云海外 hwov", "upos-sz-mirrorhwov.bilivideo.com", .overseas),
        .hkBCache: ("Bilibili 香港", "cn-hk-eq-bcache-01.bilivideo.com", .overseas)]
    nonisolated var id: String { rawValue }
    nonisolated var title: String {
        switch self {
        case .automatic: "自动选择"
        case .baseURL: "基础 URL"
        case .backupURL: "备用 URL"
        case .custom: Self.customHost.map { "自定义 \($0)" } ?? "自定义 CDN"
        default: Self.hostSpecs[self]?.title ?? rawValue
        }
    }
    nonisolated var detail: String {
        switch self {
        case .automatic: "自动避开 PCDN / MCDN，并结合测速与历史表现优选"
        case .baseURL: "保留接口原始地址顺序（不推荐，可能命中 PCDN）"
        case .backupURL: "跳过 PCDN / MCDN，优先使用接口下发的纯净官方镜像"
        case .custom: "将可安全改写的媒体播放地址切换到自定义 CDN Host，接口地址不会被替换"
        case .ali, .alib, .alio1: "阿里云 CDN"
        case .cos, .cosb, .coso1, .tfTX: "腾讯云 CDN"
        case .hw, .hwb, .hwo1, .hw08c, .hw08h, .hw08ct, .tfHW: "华为云 CDN"
        case .akamai: "Akamai 海外（原样使用接口签名链接，不跨 Host 改写）"
        case .aliov, .cosov, .hwov, .hkBCache: "海外或跨境 CDN"
        }
    }
    nonisolated var host: String? {
        switch self {
        case .automatic, .baseURL, .backupURL: nil
        case .custom: Self.customHost
        default: Self.hostSpecs[self]?.host
        }
    }
    nonisolated var isManualHost: Bool { host != nil }
    nonisolated var group: PlaybackCDNGroup {
        switch self {
        case .automatic, .baseURL, .backupURL: .smart
        case .custom: .custom
        default: Self.hostSpecs[self]?.group ?? .domestic
        }
    }
    nonisolated var isOverseas: Bool { group == .overseas }
    nonisolated var requiresIntactSignedHost: Bool { self == .akamai }
    nonisolated static func preferences(in group: PlaybackCDNGroup) -> [PlaybackCDNPreference] {
        switch group {
        case .smart: [.automatic, .backupURL, .baseURL]
        case .domestic: [.ali, .alio1, .cos, .coso1, .hw, .hwo1, .hw08c, .hw08h, .tfHW, .tfTX, .alib, .cosb, .hwb,
            .hw08ct]
        case .overseas: [.hkBCache, .aliov, .cosov, .hwov, .akamai]
        case .custom: [.custom]
        }
    }
    nonisolated var cacheKey: String { self == .custom ? "\(rawValue):\(host ?? "-")" : rawValue }
    nonisolated static var customHost: String? {
        normalizedCustomHost(UserDefaults.standard.string(forKey: customHostStorageKey))
    }
    nonisolated static let quickProbeCandidates: [PlaybackCDNPreference] = [
        .ali, .alio1, .cos, .coso1, .hw, .hwo1, .hkBCache, .cosov]
    nonisolated static var manualProbeCandidates: [PlaybackCDNPreference] {
        ([.domestic, .overseas, .custom] as [PlaybackCDNGroup]).flatMap { preferences(in: $0) }.filter(\.isManualHost)
    }
    nonisolated static var domesticProbeCandidates: [PlaybackCDNPreference] {
        preferences(in: .domestic).filter(\.isManualHost) + (custom.isManualHost ? [.custom] : [])
    }
    nonisolated static func normalizedCustomHost(_ rawHost: String?) -> String? {
        guard var host = rawHost?.trimmingCharacters(in: .whitespacesAndNewlines), !host.isEmpty else { return nil }
        if let parsedHost = URL(string: host)?.host ?? URL(string: "https://\(host)")?.host { host = parsedHost }
        host = host.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        guard !host.isEmpty, host.count <= 253, host.contains(".") else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-.")
        guard host.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2,
            labels.allSatisfy({ !$0.isEmpty && $0.count <= 63 && $0.first != "-" && $0.last != "-" })
        else { return nil }
        return host
    }
    nonisolated func preferredURLs(primary: URL?, backups: [URL]) -> (primary: URL?, backups: [URL]) {
        preferredURLs(primary: primary, backups: backups,
            isCellularNetwork: CellularBiliTrafficCompatibility.currentState.isCellularNetwork)
    }
    nonisolated func preferredURLs(primary: URL?, backups: [URL], isCellularNetwork: Bool) -> (
        primary: URL?, backups: [URL]) {
        let candidates = ([primary].compactMap { $0 } + backups).removingDuplicates()
        guard !candidates.isEmpty else { return (primary, backups) }
        let ordered: [URL]
        switch self {
        case .automatic: ordered = Self.automaticCleanOrderedURLs(candidates: candidates)
        case .baseURL: ordered = candidates
        case .backupURL: ordered = Self.cleanBackupURLs(primary: primary, backups: backups)
        case .akamai: ordered = Self.intactSignedHostURLs(host: Self.akamai.host, candidates: candidates)
        default: ordered = host.map { Self.manualHostURLs(host: $0, candidates: candidates) } ?? candidates
        }
        let compatibleOrder: [URL]
        if let explicitHost = host?.lowercased(),
            CellularBiliTrafficCompatibility.classify(host: explicitHost) == .external {
            let explicitMatches = ordered.filter { $0.host?.lowercased() == explicitHost }
            let tail = ordered.filter { $0.host?.lowercased() != explicitHost }
            let prioritizedTail = CellularBiliTrafficCompatibility.prioritizedURLs(tail,
                isCellularNetwork: isCellularNetwork)
            compatibleOrder = (explicitMatches + prioritizedTail).removingDuplicates()
        } else {
            compatibleOrder = CellularBiliTrafficCompatibility.prioritizedURLs(ordered,
                isCellularNetwork: isCellularNetwork)
        }
        return (compatibleOrder.first, Array(compatibleOrder.dropFirst()))
    }
    nonisolated private static func automaticCleanOrderedURLs(candidates: [URL]) -> [URL] {
        let store = PlaybackURLPreferenceStore.shared
        let clean = candidates.filter { !$0.isPCDNOrMCDNURL }
        if !clean.isEmpty {
            return (store.orderedURLs(clean) + store.orderedURLs(candidates.filter(
                \.isPCDNOrMCDNURL))).removingDuplicates()
        }
        let orderedPCDN = store.orderedURLs(candidates)
        if let fallbackHost = Self.ali.host, let rescued = pcdnRescueURL(from: orderedPCDN,
            fallbackHost: fallbackHost) {
            return ([rescued] + orderedPCDN).removingDuplicates()
        }
        return orderedPCDN
    }
    nonisolated private static func cleanBackupURLs(primary: URL?, backups: [URL]) -> [URL] {
        let uniqueBackups = backups.removingDuplicates()
        let primaryList = [primary].compactMap { $0 }
        let backupFirst = (uniqueBackups + primaryList).removingDuplicates()
        let nonPCDN = (
            uniqueBackups.filter(\.isCleanBiliMirrorURL) + primaryList.filter(\.isCleanBiliMirrorURL)
            + uniqueBackups.filter { !$0.isCleanBiliMirrorURL && !$0.isPCDNOrMCDNURL }
            + primaryList.filter { !$0.isCleanBiliMirrorURL && !$0.isPCDNOrMCDNURL }
        ).removingDuplicates()
        if !nonPCDN.isEmpty { return (nonPCDN + backupFirst).removingDuplicates() }
        if let fallbackHost = Self.ali.host, let rescued = pcdnRescueURL(from: backupFirst,
            fallbackHost: fallbackHost) {
            return ([rescued] + backupFirst).removingDuplicates()
        }
        return backupFirst
    }
    nonisolated private static func intactSignedHostURLs(host: String?, candidates: [URL]) -> [URL] {
        guard let targetHost = host?.lowercased() else { return candidates }
        let matched = candidates.filter { $0.host?.lowercased() == targetHost }
        return matched.isEmpty ? candidates : (matched + candidates).removingDuplicates()
    }
    nonisolated private static func manualHostURLs(host: String, candidates: [URL]) -> [URL] {
        var akamaiFallback, mcdnResource, upgcxcodeFallback: URL?
        for url in candidates {
            if url.isRewritableBiliMirrorURL {
                if url.hasMCDNQuery {
                    upgcxcodeFallback = upgcxcodeFallback ?? url
                } else if url.isAkamaiHost {
                    akamaiFallback = akamaiFallback ?? url
                } else if let rewritten = url.rewritingHost(host) {
                    return ([rewritten] + candidates).removingDuplicates()
                }
                continue
            }
            if url.isMCDNResourceURL {
                mcdnResource = mcdnResource ?? url
            } else if url.isUPGCXCodeURL {
                upgcxcodeFallback = upgcxcodeFallback ?? url
            } else if url.isSZBDYDURL, let rewritten = url.rewritingSZBDYDURL(fallbackHost: host) {
                return ([rewritten] + candidates).removingDuplicates()
            }
        }
        if let rewritten = upgcxcodeFallback?.rewritingHost(host) ?? mcdnResource?.proxiedTFURL
            ?? akamaiFallback?.rewritingHost(host) { return ([rewritten] + candidates).removingDuplicates() }
        return candidates
    }
    nonisolated private static func pcdnRescueURL(from candidates: [URL], fallbackHost: String) -> URL? {
        var upgcxcodeFallback, mcdnResource: URL?
        for url in candidates {
            if url.isSZBDYDURL, let rewritten = url.rewritingSZBDYDURL(fallbackHost: fallbackHost) { return rewritten }
            if url.isMCDNResourceURL {
                mcdnResource = mcdnResource ?? url
            } else if url.isUPGCXCodeURL { upgcxcodeFallback = upgcxcodeFallback ?? url }
        }
        return upgcxcodeFallback?.rewritingHost(fallbackHost) ?? mcdnResource?.proxiedTFURL
    }
}

extension URL {
    fileprivate nonisolated var isUPGCXCodeURL: Bool { path.contains("/upgcxcode/") }
    fileprivate nonisolated var isAkamaiHost: Bool { host?.lowercased() == PlaybackCDNPreference.akamai.host }
    fileprivate nonisolated var isCleanBiliMirrorURL: Bool { isRewritableBiliMirrorURL && !hasMCDNQuery }
    fileprivate nonisolated var isIPorMCDNHost: Bool {
        guard let host = host?.lowercased() else { return false }
        return host.contains(".mcdn.bilivideo.") || Self.isIPv4LiteralHost(host)
    }
    fileprivate nonisolated var isMCDNHost: Bool {
        isIPorMCDNHost || host?.lowercased().hasSuffix(".edge.mountaintoys.cn") == true
    }
    fileprivate nonisolated var isPCDNOrMCDNURL: Bool { isMCDNResourceURL || isMCDNHost || hasMCDNQuery || isSZBDYDURL }
    fileprivate nonisolated var isRewritableBiliMirrorURL: Bool {
        guard isUPGCXCodeURL, let host = host?.lowercased(), host.isKnownBiliMediaCDNHost else { return false }
        return (host.hasPrefix("upos-") && !host.contains("-302."))
            || host.hasPrefix("upos-tf-") || host.hasPrefix("proxy-tf-")
    }
    fileprivate nonisolated var isMCDNResourceURL: Bool {
        isIPorMCDNHost && Self.isMCDNResourcePath(path)
    }
    fileprivate nonisolated var isSZBDYDURL: Bool { host?.localizedCaseInsensitiveContains("szbdyd.com") == true }
    fileprivate nonisolated var hasMCDNQuery: Bool {
        guard let query = query, query.localizedCaseInsensitiveContains("mcdn") else { return false }
        return URLComponents(url: self, resolvingAgainstBaseURL: false)?.queryItems?.contains {
            $0.name.localizedCaseInsensitiveCompare("os") == .orderedSame
                && $0.value?.localizedCaseInsensitiveCompare("mcdn") == .orderedSame
        } == true
    }
    nonisolated static func isIPv4LiteralHost(_ host: String) -> Bool {
        let bytes = Array(host.utf8)
        guard bytes.count >= 7, bytes.count <= 15 else { return false }
        var parts = 0
        var digitsInPart = 0
        for byte in bytes {
            if byte == 0x2E { // '.'
                guard digitsInPart >= 1, digitsInPart <= 3 else { return false }
                parts += 1
                digitsInPart = 0
            } else if byte >= 0x30 && byte <= 0x39 {
                digitsInPart += 1
                if digitsInPart > 3 { return false }
            } else {
                return false
            }
        }
        return parts == 3 && digitsInPart >= 1 && digitsInPart <= 3
    }
    nonisolated static func isMCDNResourcePath(_ path: String) -> Bool {
        let bytes = Array(path.utf8)
        guard bytes.count >= 12, bytes[0] == 0x2F, bytes[1] == 0x76 else { return false } // "/v"
        var index = 2
        while index < bytes.count, bytes[index] >= 0x30, bytes[index] <= 0x39 { index += 1 }
        guard index > 2 else { return false }
        let suffix: [UInt8] = [0x2F, 0x72, 0x65, 0x73, 0x6F, 0x75, 0x72, 0x63, 0x65] // "/resource"
        guard index + suffix.count <= bytes.count else { return false }
        for offset in 0..<suffix.count where bytes[index + offset] != suffix[offset] { return false }
        return true
    }
    fileprivate nonisolated var proxiedTFURL: URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "proxy-tf-all-ws.bilivideo.com"
        components.queryItems = [URLQueryItem(name: "url", value: absoluteString)]
        return components.url
    }
    fileprivate nonisolated func rewritingHost(_ host: String) -> URL? {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return nil }
        components.host = host
        return components.url
    }
    fileprivate nonisolated func rewritingSZBDYDURL(fallbackHost: String) -> URL? {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return nil }
        let sourceHost = components.queryItems?.first {
            $0.name.localizedCaseInsensitiveCompare("xy_usource") == .orderedSame
        }?.value
        components.scheme = "https"
        components.host = sourceHost?.isEmpty == false ? sourceHost : fallbackHost
        components.port = 443
        return components.url
    }
}

extension String {
    fileprivate nonisolated var isKnownBiliMediaCDNHost: Bool {
        contains(".bilivideo.") || contains(".acgvideo.") || contains(".akamaized.")
            || hasSuffix(".edge.mountaintoys.cn")
    }
}

nonisolated final class PlaybackURLPreferenceStore: @unchecked Sendable {
    static let shared = PlaybackURLPreferenceStore()
    private let lock = NSLock()
    private let ttl: TimeInterval = 24 * 60 * 60
    private let maxScoreCount = 256
    private let storeURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PlaybackURLPreferenceScores.json")
    private var scores: [String: HostScore] = [:]
    private var hasLoadedStore = false
    private var persistTask: Task<Void, Never>?
    private var persistDirty = false
    private init() {}
    func orderedURLs(_ urls: [URL]) -> [URL] {
        let urls = urls.removingDuplicates()
        guard urls.count > 1 else { return urls }
        loadStoreIfNeeded()
        let (scoredURLs, shouldDemotePrimary) = lock.withLock {
            let scored = urls.enumerated().map { index, url -> (index: Int, url: URL, score: Double?) in
                guard let host = url.host, let score = scores[scoreKey(for: host)], score.isUsefulForAutomaticOrdering
                else { return (index, url, nil) }
                return (index, url, score.rankScore)
            }
            let demote = urls.first?.host.flatMap { scores[scoreKey(for: $0)] }?.shouldDemoteInAutomaticOrdering == true
            return (scored, demote)
        }
        guard scoredURLs.filter({ $0.score != nil }).count >= 2 || shouldDemotePrimary else { return urls }
        return scoredURLs.sorted { lhs, rhs in
            switch (lhs.score, rhs.score) {
            case (let left?, let right?): return abs(left - right) > 60 ? left < right : lhs.index < rhs.index
            case (.some, .none): return !(lhs.index == 0 && shouldDemotePrimary) && lhs.index < rhs.index
            case (.none, .some): return (rhs.index == 0 && shouldDemotePrimary) || lhs.index < rhs.index
            case (.none, .none): return lhs.index < rhs.index
            }
        }.map(\.url)
    }
    func record(url: URL, elapsedMilliseconds: Double, bytes: Int64, succeeded: Bool,
        networkClass: PlaybackEnvironment.NetworkClass = PlaybackEnvironment.current.networkClass) {
        guard let host = url.host else { return }
        mutateScore(host: host, networkClass: networkClass) { score in
            score.record(elapsedMilliseconds: elapsedMilliseconds, bytes: bytes, succeeded: succeeded, date: Date())
        }
    }
    func recordPlaybackFeedback(url: URL, observedKilobitsPerSecond: Int, transferMilliseconds: Int, bytes: Int64,
        stallCount: Int, networkClass: PlaybackEnvironment.NetworkClass = PlaybackEnvironment.current.networkClass) {
        guard let host = url.host else { return }
        let boundedTransfer = min(max(Double(transferMilliseconds), 10), 8_000)
        let syntheticBytes: Int64
        if bytes > 0 {
            syntheticBytes = bytes
        } else if observedKilobitsPerSecond > 0, transferMilliseconds > 0 {
            syntheticBytes = Int64(
                (Double(observedKilobitsPerSecond) * 1_000 / 8) * max(Double(transferMilliseconds) / 1_000, 0.001))
        } else { syntheticBytes = 0 }
        guard syntheticBytes > 0 || stallCount > 0 else { return }
        mutateScore(host: host, networkClass: networkClass) { score in
            let now = Date()
            if syntheticBytes > 0 {
                score.record(elapsedMilliseconds: boundedTransfer, bytes: syntheticBytes, succeeded: true, date: now)
            }
            if stallCount > 0 {
                let penalty = min(max(boundedTransfer + Double(stallCount) * 900, 900), 8_000)
                for _ in 0..<min(stallCount, 4) {
                    score.record(elapsedMilliseconds: penalty, bytes: 0, succeeded: false, date: now)
                }
            }
        }
    }
    func rankedSnapshots(limit: Int = 8, currentNetworkOnly: Bool = true) -> [PlaybackURLPreferenceSnapshot] {
        loadStoreIfNeeded()
        let currentNetworkKey = PlaybackEnvironment.current.networkClass.rawValue
        let snapshots = lock.withLock { () -> [PlaybackURLPreferenceSnapshot] in
            trimExpiredLocked()
            return scores.compactMap { key, score in
                guard let snapshot = snapshot(for: key, score: score),
                    !currentNetworkOnly || snapshot.networkKey == currentNetworkKey
                else { return nil }
                return snapshot
            }
        }
        return Array(
            snapshots.sorted { lhs, rhs in
                if abs(lhs.rankScore - rhs.rankScore) > 0.01 { return lhs.rankScore < rhs.rankScore }
                if lhs.failureRatePercent != rhs.failureRatePercent {
                    return lhs.failureRatePercent < rhs.failureRatePercent
                }
                return lhs.lastUpdatedAt > rhs.lastUpdatedAt
            }.prefix(max(limit, 0)))
    }
    func snapshot(forHost host: String) -> PlaybackURLPreferenceSnapshot? {
        loadStoreIfNeeded()
        let key = scoreKey(for: host)
        return lock.withLock { scores[key].flatMap { snapshot(for: key, score: $0) } }
    }
    private func mutateScore(host: String, networkClass: PlaybackEnvironment.NetworkClass,
        update: (inout HostScore) -> Void) {
        loadStoreIfNeeded()
        lock.withLock {
            let key = "\(networkClass.rawValue)|\(host.lowercased())"
            var score = scores[key] ?? HostScore()
            update(&score)
            scores[key] = score
            trimExpiredLocked()
            trimIfNeededLocked()
            persistDirty = true
        }
        schedulePersist()
    }
    private func scoreKey(for host: String) -> String {
        "\(PlaybackEnvironment.current.networkClass.rawValue)|\(host.lowercased())"
    }
    private func snapshot(for key: String, score: HostScore) -> PlaybackURLPreferenceSnapshot? {
        let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let titles = ["wifi": "Wi-Fi", "cellular": "蜂窝网络", "constrained": "受限网络", "unknown": "未知网络"]
        return PlaybackURLPreferenceSnapshot(
            id: key, host: parts[1], networkKey: parts[0], networkTitle: titles[parts[0]] ?? parts[0],
            averageMilliseconds: Int(score.averageMilliseconds.rounded()),
            averageKilobytesPerSecond: Int(score.averageKilobytesPerSecond.rounded()), successCount: score.successCount,
            failureCount: score.failureCount, lastUpdatedAt: score.date, rankScore: score.rankScore)
    }
    private func loadStoreIfNeeded() {
        let shouldLoad = lock.withLock {
            guard !hasLoadedStore else { return false }
            hasLoadedStore = true
            return true
        }
        guard shouldLoad else { return }
        let persisted = (try? Data(contentsOf: storeURL))
            .flatMap { try? JSONDecoder().decode([String: HostScore].self, from: $0) } ?? [:]
        lock.withLock {
            scores = persisted
            trimExpiredLocked()
            trimIfNeededLocked()
        }
    }
    private func schedulePersist() {
        guard lock.withLock({ persistTask == nil }) else { return }
        let store = self
        let storeURL = storeURL
        let task = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 700_000_000)
            let snapshot = store.lock.withLock { () -> [String: HostScore] in
                store.persistDirty = false
                return store.scores
            }
            try? FileManager.default.createDirectory(
                at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(snapshot).write(to: storeURL, options: .atomic)
            let reschedule = store.lock.withLock { () -> Bool in
                store.persistTask = nil
                return store.persistDirty
            }
            if reschedule { store.schedulePersist() }
        }
        lock.withLock { persistTask = task }
    }
    private func trimExpiredLocked() {
        let expiry = Date().addingTimeInterval(-ttl)
        scores = scores.filter { $0.value.date >= expiry }
    }
    private func trimIfNeededLocked() {
        guard scores.count > maxScoreCount else { return }
        let keptKeys = Set(scores.sorted { $0.value.date > $1.value.date }.prefix(maxScoreCount).map(\.key))
        scores = scores.filter { keptKeys.contains($0.key) }
    }
    private struct HostScore: Codable, Sendable {
        var averageMilliseconds: Double = 900
        var averageKilobytesPerSecond: Double = 0
        var successCount: Int = 0
        var failureCount: Int = 0
        var date: Date = .distantPast
        var attemptCount: Int { successCount + failureCount }
        var failureRate: Double { attemptCount > 0 ? Double(failureCount) / Double(attemptCount) : 0 }
        var isUsefulForAutomaticOrdering: Bool { attemptCount >= 2 || failureCount > 0 }
        var shouldDemoteInAutomaticOrdering: Bool {
            attemptCount >= 2 && (failureRate >= 0.45 || (failureCount >= 2 && successCount == 0))
        }
        var rankScore: Double {
            let failureRate = Double(failureCount) / Double(max(attemptCount, 1))
            let throughputBonus = min(averageKilobytesPerSecond / 256.0, 300)
            return averageMilliseconds + failureRate * 1_200 + Double(min(failureCount, 8)) * 85 - throughputBonus
        }
        mutating func record(elapsedMilliseconds: Double, bytes: Int64, succeeded: Bool, date: Date) {
            let boundedElapsed = min(max(elapsedMilliseconds, 10), 8_000)
            let alpha = attemptCount == 0 ? 1.0 : 0.28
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
            if attemptCount > 80 {
                successCount = max(successCount / 2, succeeded ? 1 : 0)
                failureCount /= 2
            }
            self.date = date
        }
    }
}
