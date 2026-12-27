import Combine
import CryptoKit
import Foundation

#if DEBUG
    import OSLog
    private let dynamicContentFilterLogger = Logger(subsystem: "cc.bili", category: "DynamicDiagnostics")
#endif

nonisolated struct DynamicFeedQuery: Hashable {
    let kind: DynamicFeedKind
    let hostMID: Int?
    init(kind: DynamicFeedKind, hostMID: Int? = nil) {
        self.kind = kind
        self.hostMID = kind == .up ? hostMID : nil
    }
}

nonisolated struct DynamicFollowingPage: Decodable {
    let list: [DynamicPortalUpItem]
    let total: Int
    enum CodingKeys: CodingKey { case list, total }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        list = try container.decodeIfPresent([DynamicPortalUpItem].self, forKey: .list) ?? []
        total = container.decodeLossyIntIfPresent(forKey: .total) ?? 0
    }
}

struct DynamicFeedContentFilter {
    let libraryStore: LibraryStore
    func displayable(_ items: [DynamicFeedItem]?) -> [DynamicFeedItem] {
        (items ?? []).filter { item in
            let isDisplayable =
                item.displayText?.isEmpty == false || item.archive != nil || item.live != nil || item.paidContent != nil
                || !item.imageItems.isEmpty || item.original?.hasDisplayableContent == true || item.pgc != nil
                || item.article != nil
            #if DEBUG
                if !isDisplayable, item.author != nil {
                    dynamicContentFilterLogger.debug(
                        "Dropped empty dynamic: \(item.contentDiagnosticSummary, privacy: .public)")
                }
            #endif
            return isDisplayable
        }
    }
    func filtered(_ items: [DynamicFeedItem]) -> [DynamicFeedItem] {
        var filteredItems = items
        if libraryStore.blocksAdDynamics { filteredItems = filteredItems.filter { !$0.containsDynamicAdPromotion } }
        if libraryStore.blocksGoodsDynamics { filteredItems = filteredItems.filter { !$0.containsGoodsPromotion } }
        if libraryStore.blocksChargingVideos { filteredItems = filteredItems.filter { !$0.isChargingVideo } }
        let blockedKeywords = libraryStore.blockedDynamicKeywords
        if !blockedKeywords.isEmpty {
            filteredItems = filteredItems.filter { !$0.matchesBlockedDynamicKeywords(blockedKeywords) }
        }
        return filteredItems
    }
    func uniqueAppendItems(_ more: [DynamicFeedItem], to items: [DynamicFeedItem]) -> [DynamicFeedItem] {
        var existing = Set(items.map(\.id))
        return items + more.filter { existing.insert($0.id).inserted }
    }
}

// MARK: - Warm Cache & Disk Snapshot Store

actor DynamicFeedWarmCache {
    static let shared = DynamicFeedWarmCache()
    private let freshnessInterval: TimeInterval = 90
    private var cachedPage: DynamicFeedData?
    private var cachedAt: Date?
    private var cachedIdentityKey: String?
    private var warmTask: Task<DynamicFeedData, Error>?
    private var warmTaskIdentityKey: String?
    private var warmTaskToken: UUID?
    func page(api: BiliAPIClient, identityKey: String) async throws -> DynamicFeedData {
        if let cachedPage = cachedPage(identityKey: identityKey) { return cachedPage }
        if let warmTask, warmTaskIdentityKey == identityKey { return try await warmTask.value }
        warmTask?.cancel()
        let token = UUID()
        let task = Task(priority: .utility) { try await api.fetchDynamicFeed() }
        warmTask = task
        warmTaskIdentityKey = identityKey
        warmTaskToken = token
        do {
            let page = try await task.value
            if warmTaskToken == token {
                store(page, identityKey: identityKey)
                clearWarmTask()
            }
            return page
        } catch {
            if warmTaskToken == token { clearWarmTask() }
            throw error
        }
    }
    func prewarm(api: BiliAPIClient, identityKey: String) async {
        guard cachedPage(identityKey: identityKey) == nil else { return }
        _ = try? await page(api: api, identityKey: identityKey)
    }
    func cachedPage(identityKey: String) -> DynamicFeedData? {
        guard let cachedPage, let cachedAt, cachedIdentityKey == identityKey,
            Date().timeIntervalSince(cachedAt) < freshnessInterval
        else { return nil }
        return cachedPage
    }
    func store(_ page: DynamicFeedData, identityKey: String) {
        cachedPage = page
        cachedAt = Date()
        cachedIdentityKey = identityKey
    }
    func clear() {
        warmTask?.cancel()
        clearWarmTask()
        cachedPage = nil
        cachedAt = nil
        cachedIdentityKey = nil
    }
    private func clearWarmTask() {
        warmTask = nil
        warmTaskIdentityKey = nil
        warmTaskToken = nil
    }
}

actor DynamicFeedDiskSnapshotStore {
    static let shared = DynamicFeedDiskSnapshotStore()
    private let directory: URL
    private let freshnessInterval: TimeInterval
    private let maximumSnapshotCount: Int
    private let fileManager: FileManager
    init(
        directory: URL = URL.cachesDirectory.appending(path: "DynamicFeedSnapshots", directoryHint: .isDirectory),
        freshnessInterval: TimeInterval = 3_600, maximumSnapshotCount: Int = 4, fileManager: FileManager = .default
    ) {
        self.directory = directory
        self.freshnessInterval = max(freshnessInterval, 0)
        self.maximumSnapshotCount = max(maximumSnapshotCount, 1)
        self.fileManager = fileManager
    }
    nonisolated static func accountIdentity(for userMID: Int?) -> String? {
        guard let userMID, userMID > 0 else { return nil }
        return "account-\(userMID)"
    }
    func freshData(for identityKey: String, now: Date = Date()) -> Data? {
        let startedAt = Date()
        guard let fileURL = fileURL(for: identityKey),
            let modifiedAt = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate
        else {
            ResourceLoadingDiagnostics.shared.record(
                .dynamicSnapshotMiss, durationMilliseconds: elapsedMilliseconds(since: startedAt))
            StartupAccelerationMetricsStore.shared.recordSnapshot(.miss, surface: .dynamic)
            return nil
        }
        let age = now.timeIntervalSince(modifiedAt)
        guard age <= freshnessInterval else {
            try? fileManager.removeItem(at: fileURL)
            ResourceLoadingDiagnostics.shared.record(
                .dynamicSnapshotExpired, durationMilliseconds: Int((age * 1_000).rounded()))
            StartupAccelerationMetricsStore.shared.recordSnapshot(.expired, surface: .dynamic)
            return nil
        }
        guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else {
            ResourceLoadingDiagnostics.shared.record(
                .dynamicSnapshotMiss, durationMilliseconds: elapsedMilliseconds(since: startedAt))
            StartupAccelerationMetricsStore.shared.recordSnapshot(.miss, surface: .dynamic)
            return nil
        }
        ResourceLoadingDiagnostics.shared.record(
            .dynamicSnapshotHit, durationMilliseconds: Int((age * 1_000).rounded()),
            details: ["bytes": data.count.formatted()])
        StartupAccelerationMetricsStore.shared.recordSnapshot(.hit, surface: .dynamic)
        return data
    }
    func store(_ data: Data, for identityKey: String) {
        guard !data.isEmpty, let fileURL = fileURL(for: identityKey) else { return }
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            if let files = try? fileManager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]),
                files.count > maximumSnapshotCount
            {
                let modDate: (URL) -> Date = {
                    (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                        ?? .distantPast
                }
                files.sorted { modDate($0) > modDate($1) }.dropFirst(maximumSnapshotCount).forEach {
                    try? fileManager.removeItem(at: $0)
                }
            }
            ResourceLoadingDiagnostics.shared.record(
                .dynamicSnapshotSaved, value: data.count, details: ["bytes": data.count.formatted()])
        } catch {}
    }
    func removeData(for identityKey: String) {
        if let fileURL = fileURL(for: identityKey) { try? fileManager.removeItem(at: fileURL) }
    }
    func clear() { try? fileManager.removeItem(at: directory) }
    private func fileURL(for identityKey: String) -> URL? {
        guard let trimmedKey = identityKey.trimmedNil else { return nil }
        let digest = BiliFastHexEncoder.sha256LowercaseHex(trimmedKey)
        return directory.appending(path: "\(digest).json")
    }
    private func elapsedMilliseconds(since startedAt: Date) -> Int {
        max(0, Int((Date().timeIntervalSince(startedAt) * 1_000).rounded()))
    }
}

// MARK: - Lifecycle & Prefetch Coordinators

nonisolated enum DynamicVisibleDetailPrewarmPolicy {
    static let maxPrewarmedPerFeed = 48
    static let maxPrewarmedPerFeedCellular = 24
    static let maxDetailPrewarmPerStop = 6
    static let visiblePrewarmStepSpacingNanoseconds: UInt64 = 60_000_000
    static let maxVisiblePlayURLPrewarmedPerFeed = 36
    static let maxVisiblePlayURLPrewarmedPerFeedCellular = 20
    static let maxVisibleRoutePlanPrewarmedPerFeed = 24
    static let maxVisibleRoutePlanPrewarmedPerFeedCellular = 20
    static let maxVisibleRoutePlanPerStop = 4
    static let maxVisibleRoutePlanPerStopCellular = 4
    static let maxVisiblePlayURLPrewarmPerStop = 6
    static let debounceNanoseconds: UInt64 = 160_000_000
    static let cellularDebounceNanoseconds: UInt64 = 200_000_000

    static func maxPrewarmedCount(for environment: PlaybackEnvironment) -> Int {
        if !environment.shouldPreferConservativePlayback { return maxPrewarmedPerFeed }
        if LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment) {
            return maxPrewarmedPerFeedCellular
        }
        return 0
    }

    static func maxVisiblePlayURLPrewarmedCount(for environment: PlaybackEnvironment) -> Int {
        if !environment.shouldPreferConservativePlayback { return maxVisiblePlayURLPrewarmedPerFeed }
        if LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment) {
            return maxVisiblePlayURLPrewarmedPerFeedCellular
        }
        return 0
    }

    static func debounceNanoseconds(for environment: PlaybackEnvironment) -> UInt64 {
        environment.networkClass == .cellular ? cellularDebounceNanoseconds : debounceNanoseconds
    }

    static func videoBVID(for item: DynamicFeedItem) -> String? {
        if let bvid = item.archive?.bvid, !bvid.isEmpty { return bvid }
        if let bvid = item.original?.archive?.bvid, !bvid.isEmpty { return bvid }
        return nil
    }

    static func shouldAllowPrewarm(
        bvid: String,
        alreadyRequested: Set<String>,
        prewarmedCount: Int,
        environment: PlaybackEnvironment = .current
    ) -> Bool {
        let limit = maxPrewarmedCount(for: environment)
        guard limit > 0, !bvid.isEmpty, !bvid.hasPrefix("av"),
            prewarmedCount < limit, !alreadyRequested.contains(bvid)
        else { return false }
        return true
    }

    static func shouldAllowVisiblePlayURLPrewarm(
        bvid: String,
        alreadyPrewarmed: Set<String>,
        prewarmedCount: Int,
        warmedInCurrentStop: Int,
        environment: PlaybackEnvironment = .current
    ) -> Bool {
        let limit = maxVisiblePlayURLPrewarmedCount(for: environment)
        guard limit > 0, !bvid.isEmpty, !bvid.hasPrefix("av"),
            prewarmedCount < limit, warmedInCurrentStop < maxVisiblePlayURLPrewarmPerStop,
            !alreadyPrewarmed.contains(bvid)
        else { return false }
        return true
    }

    static func maxVisibleRoutePlanPrewarmedCount(for environment: PlaybackEnvironment) -> Int {
        if !environment.shouldPreferConservativePlayback { return maxVisibleRoutePlanPrewarmedPerFeed }
        if LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment) {
            return maxVisibleRoutePlanPrewarmedPerFeedCellular
        }
        return 0
    }

    static func maxVisibleRoutePlanPerStop(for environment: PlaybackEnvironment) -> Int {
        if !environment.shouldPreferConservativePlayback { return maxVisibleRoutePlanPerStop }
        if LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment) {
            return maxVisibleRoutePlanPerStopCellular
        }
        return 0
    }

    static func shouldWarmRoutePlanForVisibleCard(
        routePlanWarmedCount: Int,
        warmedInCurrentStop: Int,
        environment: PlaybackEnvironment = .current
    ) -> Bool {
        warmedInCurrentStop < maxVisibleRoutePlanPerStop(for: environment)
            && routePlanWarmedCount < maxVisibleRoutePlanPrewarmedCount(for: environment)
    }
}

@MainActor final class DynamicFeedResourcePrefetchCoordinator {
    private let api: BiliAPIClient
    private let libraryStore: LibraryStore
    private var imagePrefetchTask, playbackPreloadTask, visibleDetailPrewarmTask: Task<Void, Never>?
    private var visibleVideoBVIDs: [String] = []
    private var currentlyVisibleVideoBVIDs = Set<String>()
    private var prewarmedDetailBVIDs = Set<String>()
    private var prewarmedPlayURLBVIDs = Set<String>()
    private var visibleRoutePlanWarmedCount = 0
    private var isPaused = false
    private let resourcePrefetchDebouncer = TaskDebouncer()
    init(api: BiliAPIClient, libraryStore: LibraryStore) {
        self.api = api
        self.libraryStore = libraryStore
    }
    deinit {
        imagePrefetchTask?.cancel()
        playbackPreloadTask?.cancel()
        visibleDetailPrewarmTask?.cancel()
    }
    private static var isActivePlaybackRunning: Bool {
        guard let player = ActivePlaybackCoordinator.shared.currentActivePlayer() else { return false }
        return player.isPlaying || player.isBuffering
            || player.playbackPhase == .preparing || player.playbackPhase == .buffering
    }
    var visibleVideoCountForTesting: Int { currentlyVisibleVideoBVIDs.count }
    func pauseVisibleDetailPrewarm() {
        isPaused = true
        resourcePrefetchDebouncer.cancel()
        imagePrefetchTask?.cancel()
        imagePrefetchTask = nil
        playbackPreloadTask?.cancel()
        playbackPreloadTask = nil
        visibleDetailPrewarmTask?.cancel()
        visibleDetailPrewarmTask = nil
        visibleVideoBVIDs.removeAll()
    }
    func resumeVisibleDetailPrewarmIfNeeded() {
        isPaused = false
        let env = PlaybackEnvironment.current
        for bvid in currentlyVisibleVideoBVIDs {
            let needsDetail = DynamicVisibleDetailPrewarmPolicy.shouldAllowPrewarm(
                bvid: bvid, alreadyRequested: prewarmedDetailBVIDs, prewarmedCount: prewarmedDetailBVIDs.count,
                environment: env)
            let needsPlayURL = DynamicVisibleDetailPrewarmPolicy.shouldAllowVisiblePlayURLPrewarm(
                bvid: bvid, alreadyPrewarmed: prewarmedPlayURLBVIDs, prewarmedCount: prewarmedPlayURLBVIDs.count,
                warmedInCurrentStop: 0, environment: env)
            guard (needsDetail || needsPlayURL), !visibleVideoBVIDs.contains(bvid) else { continue }
            visibleVideoBVIDs.append(bvid)
        }
        scheduleVisibleDetailPrewarm()
    }
    func resetVisibleDetailPrewarm() {
        pauseVisibleDetailPrewarm()
        isPaused = false
        currentlyVisibleVideoBVIDs.removeAll()
        prewarmedDetailBVIDs.removeAll()
        prewarmedPlayURLBVIDs.removeAll()
        visibleRoutePlanWarmedCount = 0
    }
    func recordVisibleVideoCard(bvid: String) {
        guard !bvid.isEmpty, !bvid.hasPrefix("av") else { return }
        currentlyVisibleVideoBVIDs.insert(bvid)
        guard !isPaused else { return }
        let env = PlaybackEnvironment.current
        let needsDetail = DynamicVisibleDetailPrewarmPolicy.shouldAllowPrewarm(
            bvid: bvid, alreadyRequested: prewarmedDetailBVIDs, prewarmedCount: prewarmedDetailBVIDs.count,
            environment: env)
        let needsPlayURL = DynamicVisibleDetailPrewarmPolicy.shouldAllowVisiblePlayURLPrewarm(
            bvid: bvid, alreadyPrewarmed: prewarmedPlayURLBVIDs, prewarmedCount: prewarmedPlayURLBVIDs.count,
            warmedInCurrentStop: 0, environment: env)
        guard needsDetail || needsPlayURL else { return }
        if !visibleVideoBVIDs.contains(bvid) {
            visibleVideoBVIDs.append(bvid)
        }
        scheduleVisibleDetailPrewarm()
    }
    func recordVideoCardDisappearance(bvid: String) {
        currentlyVisibleVideoBVIDs.remove(bvid)
        visibleVideoBVIDs.removeAll { $0 == bvid }
    }
    private func scheduleVisibleDetailPrewarm() {
        guard !isPaused, visibleDetailPrewarmTask == nil, !visibleVideoBVIDs.isEmpty,
            !Self.isActivePlaybackRunning
        else { return }
        let api = self.api
        visibleDetailPrewarmTask = Task(priority: .utility) { [weak self] in
            defer { self?.visibleDetailPrewarmTask = nil }
            try? await Task.sleep(
                nanoseconds: DynamicVisibleDetailPrewarmPolicy.debounceNanoseconds(for: PlaybackEnvironment.current))
            await withTaskGroup(of: Void.self) { group in
                var warmedDetailInThisStop = 0
                var scheduledPlayURLInThisStop = 0
                while let self, !Task.isCancelled, !self.isPaused,
                    !Self.isActivePlaybackRunning,
                    warmedDetailInThisStop < DynamicVisibleDetailPrewarmPolicy.maxDetailPrewarmPerStop,
                    DynamicVisibleDetailPrewarmPolicy.maxPrewarmedCount(for: PlaybackEnvironment.current) > 0,
                    let nextBVID = self.visibleVideoBVIDs.first
                {
                    self.visibleVideoBVIDs.removeFirst()
                    let envNow = PlaybackEnvironment.current
                    let needsDetail = DynamicVisibleDetailPrewarmPolicy.shouldAllowPrewarm(
                        bvid: nextBVID, alreadyRequested: self.prewarmedDetailBVIDs,
                        prewarmedCount: self.prewarmedDetailBVIDs.count, environment: envNow)
                    let needsPlayURL = DynamicVisibleDetailPrewarmPolicy.shouldAllowVisiblePlayURLPrewarm(
                        bvid: nextBVID, alreadyPrewarmed: self.prewarmedPlayURLBVIDs,
                        prewarmedCount: self.prewarmedPlayURLBVIDs.count,
                        warmedInCurrentStop: scheduledPlayURLInThisStop, environment: envNow)
                    guard self.currentlyVisibleVideoBVIDs.contains(nextBVID), needsDetail || needsPlayURL else {
                        continue
                    }
                    if warmedDetailInThisStop > 0 {
                        try? await Task.sleep(
                            nanoseconds: DynamicVisibleDetailPrewarmPolicy.visiblePrewarmStepSpacingNanoseconds)
                        guard !Task.isCancelled, !self.isPaused, !Self.isActivePlaybackRunning,
                            self.currentlyVisibleVideoBVIDs.contains(nextBVID)
                        else { continue }
                    }
                    self.prewarmedDetailBVIDs.insert(nextBVID)
                    warmedDetailInThisStop += 1
                    let playURLStopSlot = scheduledPlayURLInThisStop
                    let shouldAttemptPlayURL = DynamicVisibleDetailPrewarmPolicy.shouldAllowVisiblePlayURLPrewarm(
                        bvid: nextBVID, alreadyPrewarmed: self.prewarmedPlayURLBVIDs,
                        prewarmedCount: self.prewarmedPlayURLBVIDs.count + scheduledPlayURLInThisStop,
                        warmedInCurrentStop: playURLStopSlot, environment: envNow)
                    let shouldWarmRoutePlan =
                        shouldAttemptPlayURL
                        && DynamicVisibleDetailPrewarmPolicy.shouldWarmRoutePlanForVisibleCard(
                            routePlanWarmedCount: self.visibleRoutePlanWarmedCount,
                            warmedInCurrentStop: playURLStopSlot, environment: envNow)
                    if shouldAttemptPlayURL {
                        scheduledPlayURLInThisStop += 1
                        if shouldWarmRoutePlan { self.visibleRoutePlanWarmedCount += 1 }
                    }
                    let preferredQuality = self.libraryStore.effectivePreferredVideoQuality
                    let cdnPreference = self.libraryStore.effectivePlaybackCDNPreference
                    group.addTask(priority: .utility) { [weak self] in
                        let resolvedDetail: VideoItem?
                        if let cached = await VideoPreloadCenter.shared.cachedDetail(for: nextBVID) {
                            resolvedDetail = cached
                        } else {
                            resolvedDetail = try? await VideoPreloadCenter.shared.detail(
                                for: nextBVID, api: api, priority: .utility)
                        }
                        guard shouldAttemptPlayURL else { return }
                        let canProceed = await MainActor.run { [weak self] () -> Bool in
                            guard let self, !Task.isCancelled, !self.isPaused,
                                !Self.isActivePlaybackRunning,
                                self.currentlyVisibleVideoBVIDs.contains(nextBVID)
                            else {
                                if shouldWarmRoutePlan {
                                    self?.visibleRoutePlanWarmedCount = max(0, (self?.visibleRoutePlanWarmedCount ?? 1) - 1)
                                }
                                return false
                            }
                            return true
                        }
                        guard canProceed, let resolvedDetail,
                            let cid = resolvedDetail.cid ?? resolvedDetail.pages?.first?.cid, cid > 0
                        else {
                            if shouldWarmRoutePlan {
                                await MainActor.run { [weak self] in
                                    guard let self else { return }
                                    self.visibleRoutePlanWarmedCount = max(0, self.visibleRoutePlanWarmedCount - 1)
                                }
                            }
                            return
                        }
                        await VideoPreloadCenter.shared.updatePlaybackPreferences(
                            preferredQuality: preferredQuality, cdnPreference: cdnPreference)
                        let accepted = await VideoPreloadCenter.shared.preloadPlayInfo(
                            resolvedDetail, api: api, preferredQuality: preferredQuality,
                            cdnPreference: cdnPreference, priority: .utility, warmsMedia: shouldWarmRoutePlan,
                            mediaWarmupMode: .routePlanOnly, mediaWarmupDelay: 0, preloadSource: "dynamicVisible")
                        await MainActor.run { [weak self] in
                            guard let self else { return }
                            if accepted {
                                self.prewarmedPlayURLBVIDs.insert(nextBVID)
                            } else if shouldWarmRoutePlan {
                                self.visibleRoutePlanWarmedCount = max(0, self.visibleRoutePlanWarmedCount - 1)
                            }
                        }
                    }
                }
            }
        }
    }
    func scheduleResourcePrefetch(for items: [DynamicFeedItem], initialDelay: TimeInterval) {
        if initialDelay <= 0.12 {
            Task { await ResourceLoadingForegroundPriorityGate.shared.beginFirstScreenPriorityWindow(for: .dynamic) }
        }
        let environment = PlaybackEnvironment.current
        let snapshot = Array(items.prefix(environment.shouldPreferConservativePlayback ? 5 : 12))
        let adaptiveDelay = initialDelay + (environment.shouldPreferConservativePlayback ? 0.30 : 0.04)
        resourcePrefetchDebouncer.schedule(delay: .milliseconds(max(Int64((adaptiveDelay * 1000).rounded()), 40))) {
            [weak self] in
            guard let self else { return }
            self.scheduleImagePrefetch(for: snapshot)
            if !environment.shouldPreferConservativePlayback {
                self.schedulePlaybackPreload(for: snapshot, initialDelay: 0.15)
            }
        }
    }
    #if DEBUG
        var debugPrewarmedDetailBVIDCount: Int { prewarmedDetailBVIDs.count }
    #endif
    private func scheduleImagePrefetch(for items: [DynamicFeedItem]) {
        imagePrefetchTask?.cancel()
        let conservative = PlaybackEnvironment.current.shouldPreferConservativePlayback
        let plan = dynamicImagePrefetchPlan(for: items, conservative: conservative)
        guard !plan.avatars.isEmpty || !plan.compact.isEmpty || !plan.expanded.isEmpty || !plan.covers.isEmpty else {
            return
        }
        let compactSize = DynamicImageThumbnailSizing.targetPixelSize(
            usesExpandedImage: false, usesCompactImages: conservative)
        let expandedSize = DynamicImageThumbnailSizing.targetPixelSize(
            usesExpandedImage: true, usesCompactImages: conservative)
        let coverSize = conservative ? 360 : 480
        let maxConcurrency = conservative ? 2 : 6
        imagePrefetchTask = Task(priority: .utility) {
            guard !Task.isCancelled else { return }
            async let compactImages: Void = RemoteImageCache.shared.prefetch(
                plan.compact, targetPixelSize: compactSize, maximumConcurrentLoads: maxConcurrency)
            async let covers: Void = RemoteImageCache.shared.prefetch(
                plan.covers, targetPixelSize: coverSize, maximumConcurrentLoads: maxConcurrency)
            async let expandedImages: Void = RemoteImageCache.shared.prefetch(
                plan.expanded, targetPixelSize: expandedSize, maximumConcurrentLoads: conservative ? 1 : 3)
            async let avatars: Void = RemoteImageCache.shared.prefetch(
                plan.avatars, targetPixelSize: 96, maximumConcurrentLoads: conservative ? 1 : 3)
            _ = await (compactImages, covers, expandedImages, avatars)
        }
    }
    private func dynamicImagePrefetchPlan(for items: [DynamicFeedItem], conservative: Bool) -> (
        avatars: [RemoteImageSource], compact: [RemoteImageSource], expanded: [RemoteImageSource],
        covers: [RemoteImageSource]
    ) {
        var avatars = [RemoteImageSource]()
        var compact = [RemoteImageSource]()
        var expanded = [RemoteImageSource]()
        var covers = [RemoteImageSource]()
        var seenURLs = Set<String>()
        let coverSize = conservative ? 360 : 480
        let expandedSize = DynamicImageThumbnailSizing.targetPixelSize(
            usesExpandedImage: true, usesCompactImages: conservative)
        var scheduledImageCount = 0
        func appendCover(_ rawSource: String?) {
            guard let source = rawSource, seenURLs.insert(source).inserted,
                let coverURL = URL(
                    string: source.biliCoverThumbnailURL(width: coverSize, height: Int(Double(coverSize) * 9 / 16)))
            else { return }
            covers.append(RemoteImageSource(url: coverURL, fallbackURL: URL(string: source)))
        }
        for item in items.prefix(conservative ? 5 : 8) {
            if let source = item.author?.face?.normalizedBiliURL(), seenURLs.insert(source).inserted,
                let avatarURL = URL(string: source.biliAvatarThumbnailURL(size: 96))
            {
                avatars.append(RemoteImageSource(url: avatarURL, fallbackURL: URL(string: source)))
            }
            for image in item.imageItems.prefix(conservative ? 2 : 3) {
                guard scheduledImageCount < (conservative ? 4 : 6), let sourceURL = image.normalizedURL,
                    seenURLs.insert(sourceURL).inserted,
                    let request = DynamicImageThumbnailSizing.prefetchRequest(
                        for: image, imageCount: item.imageItems.count, usesCompactImages: conservative)
                else { continue }
                if request.targetPixelSize == expandedSize {
                    expanded.append(request.source)
                } else {
                    compact.append(request.source)
                }
                scheduledImageCount += 1
            }
            appendCover(item.archive?.asVideoItem(author: item.author)?.pic?.normalizedBiliURL())
            appendCover(item.paidContent?.normalizedCoverURL)
        }
        return (avatars, compact, expanded, covers)
    }
    private func schedulePlaybackPreload(for items: [DynamicFeedItem], initialDelay: TimeInterval) {
        playbackPreloadTask?.cancel()
        guard !PlaybackEnvironment.current.shouldPreferConservativePlayback else {
            playbackPreloadTask = nil
            return
        }
        let candidates = Array(
            items.compactMap { item -> VideoItem? in
                if let video = item.archive?.asVideoItem(author: item.author), !video.bvid.isEmpty { return video }
                if let orig = item.original, let video = orig.archive?.asVideoItem(author: orig.author),
                    !video.bvid.isEmpty
                {
                    return video
                }
                return nil
            }.prefix(6))
        guard !candidates.isEmpty else {
            playbackPreloadTask = nil
            return
        }
        let preferredQuality = libraryStore.effectivePreferredVideoQuality
        let cdnPreference = libraryStore.effectivePlaybackCDNPreference
        playbackPreloadTask = Task(priority: .background) { [weak self, api, cdnPreference] in
            if initialDelay > 0 { try? await Task.sleep(nanoseconds: UInt64(initialDelay * 1_000_000_000)) }
            let foregroundDelay = await ResourceLoadingForegroundPriorityGate.shared.backgroundDelayNanoseconds(
                for: .dynamic)
            if foregroundDelay > 0 { try? await Task.sleep(nanoseconds: foregroundDelay) }
            guard !Task.isCancelled else { return }
            await VideoPreloadCenter.shared.updatePlaybackPreferences(
                preferredQuality: preferredQuality, cdnPreference: cdnPreference)
            for (index, video) in candidates.enumerated() {
                guard !Task.isCancelled else { return }
                enum DispatchDecision { case stop, skip, dispatch }
                let decision = await MainActor.run { [weak self] () -> DispatchDecision in
                    guard let self, ActivePlaybackCoordinator.shared.currentActivePlayer() == nil else { return .stop }
                    if self.prewarmedDetailBVIDs.contains(video.bvid)
                        && self.prewarmedPlayURLBVIDs.contains(video.bvid)
                    {
                        return .skip
                    }
                    self.prewarmedDetailBVIDs.insert(video.bvid)
                    self.prewarmedPlayURLBVIDs.insert(video.bvid)
                    return .dispatch
                }
                switch decision {
                case .stop: return
                case .skip: continue
                case .dispatch: break
                }
                let isPrimary = index == 0
                await VideoPreloadCenter.shared.preloadPlayInfo(
                    video, api: api, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
                    priority: .background, warmsMedia: true, mediaWarmupMode: isPrimary ? .full : .routePlanOnly,
                    mediaWarmupDelay: isPrimary ? 0.25 : 0.35, preloadSource: "dynamic")
                if index < candidates.count - 1 { try? await Task.sleep(nanoseconds: 260_000_000) }
            }
        }
    }
}

@MainActor final class DynamicFeedLifecycleCoordinator {
    private let api: BiliAPIClient
    private let sessionStore: SessionStore
    private let libraryStore: LibraryStore
    private let contentFilter: DynamicFeedContentFilter
    private let resourcePrefetchCoordinator: DynamicFeedResourcePrefetchCoordinator
    private let feedKind: DynamicFeedKind
    private let hostMID: Int?
    private let accountIdentity: String
    private var requestGeneration = 0
    private var rawItems: [DynamicFeedItem] = []
    private var offset = ""
    private var hasMore = true
    private var seenCursors = Set<String>()
    private var topUploaderStripTask: Task<Void, Never>?
    var isLoggedIn: Bool { sessionStore.isLoggedIn }
    var hasMoreItems: Bool { hasMore }
    var nextPaginationCursor: String { offset }
    init(
        api: BiliAPIClient, sessionStore: SessionStore, libraryStore: LibraryStore,
        contentFilter: DynamicFeedContentFilter, resourcePrefetchCoordinator: DynamicFeedResourcePrefetchCoordinator,
        feedKind: DynamicFeedKind = .all, hostMID: Int? = nil
    ) {
        self.api = api
        self.sessionStore = sessionStore
        self.libraryStore = libraryStore
        self.contentFilter = contentFilter
        self.resourcePrefetchCoordinator = resourcePrefetchCoordinator
        self.feedKind = feedKind
        self.hostMID = hostMID
        accountIdentity = sessionStore.accountCacheIdentityKey(
            for: .dynamicFeed, multiAccountEnabled: libraryStore.multiAccountEnabled)
    }
    deinit { topUploaderStripTask?.cancel() }
    func prepareLoggedOutState() {
        requestGeneration &+= 1
        topUploaderStripTask?.cancel()
        topUploaderStripTask = nil
        rawItems = []
        seenCursors = []
        offset = ""
        hasMore = false
    }
    func loadInitialPage() async throws -> [DynamicFeedItem] {
        resetPagination()
        let generation = requestGeneration
        let page =
            if feedKind == .all {
                try await DynamicFeedWarmCache.shared.page(api: api, identityKey: cacheIdentityKey)
            } else { try await api.fetchDynamicFeed(kind: feedKind, hostMID: hostMID) }
        try validate(generation)
        return try await applyBatch(first: page, appending: false, generation: generation)
    }
    func cachedInitialPage() async -> [DynamicFeedItem]? {
        guard feedKind == .all else { return nil }
        resetPagination()
        let generation = requestGeneration
        guard let page = await DynamicFeedWarmCache.shared.cachedPage(identityKey: cacheIdentityKey),
            (try? validate(generation)) != nil
        else { return nil }
        let displayable = contentFilter.displayable(page.items)
        rawItems = contentFilter.uniqueAppendItems(displayable, to: [])
        let filteredItems = filteredCurrentItems()
        if !filteredItems.isEmpty { StageOneBaselineMetricsStore.shared.markDynamicFirstData() }
        resourcePrefetchCoordinator.scheduleResourcePrefetch(for: filteredItems, initialDelay: 0)
        offset = page.offset ?? ""
        hasMore = page.hasMore == true && !offset.isEmpty
        seenCursors = offset.isEmpty ? [] : [offset]
        return filteredItems
    }
    func refreshPage() async throws -> [DynamicFeedItem] {
        requestGeneration &+= 1
        let generation = requestGeneration
        let identityKey = cacheIdentityKey
        let page = try await api.fetchDynamicFeed(kind: feedKind, hostMID: hostMID, bypassCache: true)
        try validate(generation)
        if feedKind == .all { await DynamicFeedWarmCache.shared.store(page, identityKey: identityKey) }
        return try await applyBatch(first: page, appending: false, generation: generation)
    }
    func loadMorePage() async throws -> [DynamicFeedItem] {
        let generation = requestGeneration
        let page = try await api.fetchDynamicFeed(offset: offset, kind: feedKind, hostMID: hostMID)
        try validate(generation)
        return try await applyBatch(first: page, appending: true, generation: generation)
    }
    func filteredCurrentItems() -> [DynamicFeedItem] {
        contentFilter.filtered(rawItems.filter { feedKind.includes($0) })
    }
    func removeDynamic(id: String) -> [DynamicFeedItem] {
        let beforeCount = rawItems.count
        rawItems.removeAll { $0.idStr == id }
        guard rawItems.count != beforeCount else { return filteredCurrentItems() }
        return filteredCurrentItems()
    }
    func refreshTopUploaderStripItems(setItems: @escaping ([DynamicTopUploaderStripItem]) -> Void) {
        topUploaderStripTask?.cancel()
        topUploaderStripTask = Task { [api] in
            let portal = try? await api.fetchDynamicPortal()
            guard !Task.isCancelled else { return }
            let items = Self.makeTopUploaderStripItems(portal: portal, limit: 10)
            await MainActor.run { setItems(items) }
        }
    }
    private func resetPagination() {
        requestGeneration &+= 1
        offset = ""
        hasMore = true
        seenCursors = []
    }
    private var cacheIdentityKey: String {
        sessionStore.accountCacheIdentityKey(for: .dynamicFeed, multiAccountEnabled: libraryStore.multiAccountEnabled)
    }
    private func validate(_ generation: Int) throws {
        try Task.checkCancellation()
        guard generation == requestGeneration, cacheIdentityKey == accountIdentity else { throw CancellationError() }
    }
    private func applyBatch(first: DynamicFeedData, appending: Bool, generation: Int) async throws -> [DynamicFeedItem]
    {
        let base = appending ? rawItems : []
        let baseIDs = Set(base.map(\.id))
        var accumulated = base
        var cursor = appending ? offset : ""
        var visited = appending ? seenCursors : Set<String>()
        if !cursor.isEmpty { visited.insert(cursor) }
        var page = first
        var more = false
        for attempt in 0..<3 {
            try validate(generation)
            accumulated = contentFilter.uniqueAppendItems(contentFilter.displayable(page.items), to: accumulated)
            let next = page.offset ?? ""
            more = page.hasMore == true && !next.isEmpty && visited.insert(next).inserted
            cursor = next
            let visibleNew = contentFilter.filtered(
                accumulated.filter { !baseIDs.contains($0.id) && feedKind.includes($0) })
            guard visibleNew.isEmpty, more, attempt < 2 else { break }
            page = try await api.fetchDynamicFeed(offset: cursor, kind: feedKind, hostMID: hostMID)
        }
        try validate(generation)
        rawItems = accumulated
        offset = cursor
        hasMore = more
        seenCursors = visited
        let visible = filteredCurrentItems()
        resourcePrefetchCoordinator.scheduleResourcePrefetch(
            for: visible.filter { !baseIDs.contains($0.id) }, initialDelay: appending ? 0.15 : 0.05)
        if !visible.isEmpty { StageOneBaselineMetricsStore.shared.markDynamicFirstData() }
        return visible
    }
    func pauseVisibleDetailPrewarm() {
        resourcePrefetchCoordinator.pauseVisibleDetailPrewarm()
    }
    func resumeVisibleDetailPrewarmIfNeeded() {
        resourcePrefetchCoordinator.resumeVisibleDetailPrewarmIfNeeded()
    }
    func resetVisibleDetailPrewarm() {
        resourcePrefetchCoordinator.resetVisibleDetailPrewarm()
    }
    func recordVisibleVideoCard(bvid: String) {
        resourcePrefetchCoordinator.recordVisibleVideoCard(bvid: bvid)
    }
    func recordVideoCardDisappearance(bvid: String) {
        resourcePrefetchCoordinator.recordVideoCardDisappearance(bvid: bvid)
    }
    nonisolated static func makePortalUploaderItems(portal: DynamicPortalData?, limit: Int? = nil)
        -> [DynamicTopUploaderStripItem]
    {
        var items: [DynamicTopUploaderStripItem] = []
        var usedMIDs = Set<Int>()
        let updatedMIDs = Set(
            (portal?.upList?.items ?? []).compactMap { item -> Int? in
                guard item.mid > 0, item.hasUpdate == true else { return nil }
                return item.mid
            })
        for liveUser in portal?.liveUsers?.items ?? [] {
            let owner = liveUser.owner
            guard owner.mid <= 0 || usedMIDs.insert(owner.mid).inserted else { continue }
            items.append(
                DynamicTopUploaderStripItem(
                    owner: owner, liveRoom: liveUser.liveRoom,
                    hasUpdate: owner.mid > 0 && updatedMIDs.contains(owner.mid)))
            if let limit, items.count >= limit { return items }
        }
        for upItem in portal?.upList?.items ?? [] {
            let owner = upItem.owner
            guard owner.mid > 0, usedMIDs.insert(owner.mid).inserted else { continue }
            items.append(
                DynamicTopUploaderStripItem(
                    owner: owner, liveRoom: nil, hasUpdate: upItem.hasUpdate == true))
            if let limit, items.count >= limit { break }
        }
        return items
    }
    private nonisolated static func makeTopUploaderStripItems(portal: DynamicPortalData?, limit: Int)
        -> [DynamicTopUploaderStripItem]
    {
        makePortalUploaderItems(portal: portal, limit: limit)
    }
}

// MARK: - ViewModel & Holder

@MainActor final class DynamicViewModel: ObservableObject {
    let feedKind: DynamicFeedKind
    let query: DynamicFeedQuery
    var savedScrollOffset: CGFloat = 0
    @Published var items: [DynamicFeedItem] = [] {
        didSet {
            cells = cellStore.update(with: items)
            itemsRevision &+= 1
        }
    }
    private(set) var cells: [DynamicFeedCellModel] = []
    private(set) var cellStore = DynamicFeedCellStore()
    @Published private(set) var topUploaderStripItems: [DynamicTopUploaderStripItem] = [] {
        didSet { topUploaderStripRevision &+= 1 }
    }
    @Published private(set) var isTopUploaderStripLoading = false
    @Published private(set) var isRefreshing = false
    @Published var state: LoadingState = .idle
    @Published private(set) var itemsRevision = 0
    @Published private(set) var topUploaderStripRevision = 0
    private let lifecycleCoordinator: DynamicFeedLifecycleCoordinator
    private var filterCancellable: AnyCancellable?
    private var deletionCancellable: AnyCancellable?
    private var loadRequestRevision = 0
    private(set) var loadAdmission = FeedLoadAdmission()
    private var cachedInitialRefreshTask, activeRefreshTask: Task<Void, Never>?
    var hasMoreItems: Bool { lifecycleCoordinator.hasMoreItems }
    init(
        api: BiliAPIClient, libraryStore: LibraryStore, sessionStore: SessionStore, feedKind: DynamicFeedKind = .all,
        hostMID: Int? = nil
    ) {
        self.feedKind = feedKind
        query = DynamicFeedQuery(kind: feedKind, hostMID: hostMID)
        lifecycleCoordinator = DynamicFeedLifecycleCoordinator(
            api: api, sessionStore: sessionStore, libraryStore: libraryStore,
            contentFilter: DynamicFeedContentFilter(libraryStore: libraryStore),
            resourcePrefetchCoordinator: DynamicFeedResourcePrefetchCoordinator(api: api, libraryStore: libraryStore),
            feedKind: feedKind, hostMID: query.hostMID)
        filterCancellable = libraryStore.$blocksAdDynamics.combineLatest(
            libraryStore.$blocksGoodsDynamics, libraryStore.$blocksChargingVideos
        ).combineLatest(libraryStore.$blockedDynamicKeywords).removeDuplicates { lhs, rhs in
            lhs.0.0 == rhs.0.0 && lhs.0.1 == rhs.0.1 && lhs.0.2 == rhs.0.2 && lhs.1 == rhs.1
        }.dropFirst().sink { [weak self] _ in self?.items = self?.lifecycleCoordinator.filteredCurrentItems() ?? [] }
        deletionCancellable = NotificationCenter.default.publisher(for: .biliDynamicDidDelete)
            .receive(on: RunLoop.main)
            .sink { [weak self] notification in
                guard let self, let deletedID = DynamicMutationBroadcast.deletedDynamicID(from: notification) else {
                    return
                }
                self.removeDynamicLocally(id: deletedID)
            }
    }
    func removeDynamicLocally(id: String) {
        let updated = lifecycleCoordinator.removeDynamic(id: id)
        if items.contains(where: { $0.idStr == id }) || updated.count != items.count {
            items = updated
        }
    }
    deinit {
        cachedInitialRefreshTask?.cancel()
        activeRefreshTask?.cancel()
    }
    func loadInitial() async {
        guard items.isEmpty, !state.isLoading, state != .loaded else { return }
        guard lifecycleCoordinator.isLoggedIn else {
            prepareLoggedOutState()
            return
        }
        let token = loadAdmission.supersedeAndAdmit(.initial)
        loadRequestRevision = token.generation
        let requestRevision = token.generation
        var loadSucceeded = false
        defer { loadAdmission.finish(token, succeeded: loadSucceeded) }
        if let cachedItems = await lifecycleCoordinator.cachedInitialPage() {
            guard !Task.isCancelled, loadAdmission.isCurrent(token) else { return }
            items = cachedItems
            state = .loaded
            loadSucceeded = true
            refreshTopUploaderStrip()
            refreshCachedInitialPage(requestRevision: requestRevision)
            return
        }
        guard !Task.isCancelled, loadAdmission.isCurrent(token) else { return }
        state = .loading
        refreshTopUploaderStrip()
        do {
            let loadedItems = try await lifecycleCoordinator.loadInitialPage()
            guard loadAdmission.isCurrent(token) else { return }
            items = loadedItems
            state = .loaded
            loadSucceeded = true
        } catch is CancellationError { if loadAdmission.isCurrent(token) { state = .idle } } catch {
            if loadAdmission.isCurrent(token) { state = .failed(error.localizedDescription) }
        }
    }
    func refresh() async {
        guard lifecycleCoordinator.isLoggedIn else {
            prepareLoggedOutState()
            return
        }
        if let existingTask = activeRefreshTask {
            await existingTask.value
            return
        }
        let token = loadAdmission.supersedeAndAdmit(.refresh)
        loadRequestRevision = token.generation
        cachedInitialRefreshTask?.cancel()
        cachedInitialRefreshTask = nil
        isRefreshing = true
        state = .loading
        refreshTopUploaderStrip()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            var refreshSucceeded = false
            defer {
                self.loadAdmission.finish(token, succeeded: refreshSucceeded)
                if self.loadAdmission.isCurrent(token) {
                    self.isRefreshing = false
                    self.activeRefreshTask = nil
                }
            }
            do {
                let refreshedItems = try await self.lifecycleCoordinator.refreshPage()
                guard self.loadAdmission.isCurrent(token) else { return }
                self.lifecycleCoordinator.resetVisibleDetailPrewarm()
                self.cellStore.invalidate()
                self.items = refreshedItems
                self.state = .loaded
                refreshSucceeded = true
            } catch is CancellationError {
                if self.loadAdmission.isCurrent(token) { self.state = self.items.isEmpty ? .idle : .loaded }
            } catch {
                if self.loadAdmission.isCurrent(token) {
                    self.state = self.items.isEmpty ? .failed(error.localizedDescription) : .loaded
                }
            }
        }
        activeRefreshTask = task
        await task.value
    }
    func loadMoreIfNeeded(current item: DynamicFeedItem?) async {
        guard let item, FeedPaginationWindow(4).contains(item, in: items)
        else { return }
        await loadMore()
    }
    func recordVisibleVideoCard(_ item: DynamicFeedItem) {
        guard let bvid = DynamicVisibleDetailPrewarmPolicy.videoBVID(for: item) else { return }
        lifecycleCoordinator.recordVisibleVideoCard(bvid: bvid)
    }
    func recordVideoCardDisappearance(_ item: DynamicFeedItem) {
        guard let bvid = DynamicVisibleDetailPrewarmPolicy.videoBVID(for: item) else { return }
        lifecycleCoordinator.recordVideoCardDisappearance(bvid: bvid)
    }
    func pauseVisibleDetailPrewarm() {
        lifecycleCoordinator.pauseVisibleDetailPrewarm()
    }
    func resumeVisibleDetailPrewarmIfNeeded() {
        lifecycleCoordinator.resumeVisibleDetailPrewarmIfNeeded()
    }
    func loadMore() async {
        guard lifecycleCoordinator.isLoggedIn else {
            prepareLoggedOutState()
            return
        }
        guard lifecycleCoordinator.hasMoreItems, !state.isLoading, cachedInitialRefreshTask == nil else { return }
        let rawCursor = lifecycleCoordinator.nextPaginationCursor
        let cursor = rawCursor.isEmpty ? "count:\(items.count)" : rawCursor
        guard let token = loadAdmission.admit(.loadMore(cursor: cursor)) else { return }
        var loadSucceeded = false
        defer { loadAdmission.finish(token, succeeded: loadSucceeded) }
        state = .loading
        do {
            let loadedItems = try await lifecycleCoordinator.loadMorePage()
            guard loadAdmission.isCurrent(token) else { return }
            items = loadedItems
            state = .loaded
            loadSucceeded = true
        } catch { if loadAdmission.isCurrent(token) { state = .failed(error.localizedDescription) } }
    }
    private func prepareLoggedOutState() {
        loadRequestRevision = loadAdmission.supersede()
        cachedInitialRefreshTask?.cancel()
        cachedInitialRefreshTask = nil
        activeRefreshTask?.cancel()
        activeRefreshTask = nil
        isRefreshing = false
        lifecycleCoordinator.prepareLoggedOutState()
        cellStore.invalidate()
        items = []
        savedScrollOffset = 0
        topUploaderStripItems = []
        isTopUploaderStripLoading = false
        state = .idle
    }
    func invalidateAccount() { prepareLoggedOutState() }
    private func refreshCachedInitialPage(requestRevision: Int) {
        cachedInitialRefreshTask?.cancel()
        cachedInitialRefreshTask = Task { [weak self] in
            guard let self else { return }
            do {
                let refreshedItems = try await lifecycleCoordinator.refreshPage()
                guard !Task.isCancelled, requestRevision == loadRequestRevision else { return }
                items = refreshedItems
                state = .loaded
            } catch is CancellationError { return } catch {}
            if requestRevision == loadRequestRevision { cachedInitialRefreshTask = nil }
        }
    }
    func loadTopUploaderStripIfNeeded() {
        if topUploaderStripItems.isEmpty, !isTopUploaderStripLoading { refreshTopUploaderStrip() }
    }
    func refreshTopUploaderStrip() {
        guard feedKind == .all, lifecycleCoordinator.isLoggedIn else { return }
        isTopUploaderStripLoading = true
        lifecycleCoordinator.refreshTopUploaderStripItems { [weak self] items in
            self?.topUploaderStripItems = items
            self?.isTopUploaderStripLoading = false
        }
    }
}

@MainActor final class DynamicViewModelHolder: ObservableObject {
    @Published var viewModel: DynamicViewModel?
    private var observation: RenderSnapshotObserver<DynamicRenderSnapshot>?
    private var viewModels: [DynamicFeedQuery: DynamicViewModel] = [:]
    private var recentUPQueries: [DynamicFeedQuery] = []
    var topUploaderStripViewModel: DynamicViewModel? { viewModels[DynamicFeedQuery(kind: .all)] }
    init(api: BiliAPIClient? = nil, libraryStore: LibraryStore? = nil, sessionStore: SessionStore? = nil) {
        if let api, let libraryStore, let sessionStore {
            observe(DynamicViewModel(api: api, libraryStore: libraryStore, sessionStore: sessionStore))
        }
    }
    func configure(api: BiliAPIClient, libraryStore: LibraryStore, sessionStore: SessionStore) {
        if viewModel == nil {
            observe(DynamicViewModel(api: api, libraryStore: libraryStore, sessionStore: sessionStore))
        }
    }
    func reconfigure(api: BiliAPIClient, libraryStore: LibraryStore, sessionStore: SessionStore) {
        observation = nil
        viewModel = nil
        viewModels.values.forEach { $0.invalidateAccount() }
        viewModels.removeAll()
        recentUPQueries = []
        observe(DynamicViewModel(api: api, libraryStore: libraryStore, sessionStore: sessionStore))
    }
    func selectFeed(
        _ kind: DynamicFeedKind, hostMID: Int? = nil, api: BiliAPIClient, libraryStore: LibraryStore,
        sessionStore: SessionStore
    ) {
        let query = DynamicFeedQuery(kind: kind, hostMID: hostMID)
        guard kind != .up || (hostMID ?? 0) > 0, viewModel?.query != query else { return }
        observation = nil
        let model =
            viewModels[query]
            ?? DynamicViewModel(
                api: api, libraryStore: libraryStore, sessionStore: sessionStore, feedKind: kind, hostMID: hostMID)
        observe(model)
        if kind == .up {
            recentUPQueries.removeAll { $0 == query }
            recentUPQueries.append(query)
            if recentUPQueries.count > 3 {
                viewModels.removeValue(forKey: recentUPQueries.removeFirst())?.invalidateAccount()
            }
        }
    }
    private func observe(_ viewModel: DynamicViewModel) {
        viewModels[viewModel.query] = viewModel
        self.viewModel = viewModel
        observation = RenderSnapshotObserver(
            viewModel, delay: .milliseconds(16), snapshot: DynamicRenderSnapshot.init
        ) { [weak self] source in
            guard let self, self.viewModel === source else { return }
            self.objectWillChange.send()
        }
    }
}

private struct DynamicRenderSnapshot: Equatable {
    let state: LoadingState
    let hasMoreItems: Bool
    let topUploaderStripRevision: Int
    let isTopUploaderStripLoading: Bool
    let itemCount: Int
    let firstItemID, lastItemID: String?
    let itemsRevision: Int
    init(_ viewModel: DynamicViewModel) {
        state = viewModel.state
        hasMoreItems = viewModel.hasMoreItems
        topUploaderStripRevision = viewModel.topUploaderStripRevision
        isTopUploaderStripLoading = viewModel.isTopUploaderStripLoading
        itemCount = viewModel.items.count
        firstItemID = viewModel.items.first?.id
        lastItemID = viewModel.items.last?.id
        itemsRevision = viewModel.itemsRevision
    }
}
