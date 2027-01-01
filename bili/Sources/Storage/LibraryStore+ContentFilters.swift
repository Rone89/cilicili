import Combine
import Foundation
import Observation

@Observable @MainActor final class LibraryContentFilterState {
    var blocksAdDynamics = true
    var blocksGoodsDynamics = true
    var blocksGoodsComments = true
    var blocksPinnedLotteryComments = false
    var blocksAtOnlyComments = false
    var blockedCommentAtLimit = 0
    var blockedCommentKeywords: [String] = []
    var blockedCommentAuthorMIDs: Set<Int64> = []
    var defaultCommentSort: CommentSort = .hot
    var defaultCommentReplySort: CommentSort = .hot
    var commentBodyCollapseLineLimit = LibraryStore.defaultCommentBodyCollapseLineLimit
    var commentInlineReplyExpandThreshold = LibraryStore.defaultCommentInlineReplyExpandThreshold
    var defaultCommentReplySheetViewMode: CommentReplySheetViewMode = LibraryStore.defaultCommentReplySheetViewMode
    var blocksChargingVideos = false
    var blockedDynamicKeywords: [String] = []
    var recommendMinimumDurationSeconds = 0
    var recommendMinimumViewCount = 0
    var recommendMinimumLikeRatioPercent = 0
    var blockedRecommendKeywords: [String] = []
    var appliesRecommendFiltersToRelatedVideos = false
    var blockedHomeRecommendationUPMIDs: Set<Int64> = []
    var blockedHomeRecommendationUPNames: [String: String] = [:]

    @ObservationIgnored let blocksAdDynamicsSubject = CurrentValueSubject<Bool, Never>(true)
    @ObservationIgnored let blocksGoodsDynamicsSubject = CurrentValueSubject<Bool, Never>(true)
    @ObservationIgnored let blocksChargingVideosSubject = CurrentValueSubject<Bool, Never>(false)
    @ObservationIgnored let blockedDynamicKeywordsSubject = CurrentValueSubject<[String], Never>([])
    @ObservationIgnored let blocksGoodsCommentsSubject = CurrentValueSubject<Bool, Never>(true)
    @ObservationIgnored let blocksPinnedLotteryCommentsSubject = CurrentValueSubject<Bool, Never>(false)
    @ObservationIgnored let blocksAtOnlyCommentsSubject = CurrentValueSubject<Bool, Never>(false)
    @ObservationIgnored let blockedCommentAtLimitSubject = CurrentValueSubject<Int, Never>(0)
    @ObservationIgnored let blockedCommentKeywordsSubject = CurrentValueSubject<[String], Never>([])
    @ObservationIgnored let blockedCommentAuthorMIDsSubject = CurrentValueSubject<Set<Int64>, Never>([])
    @ObservationIgnored let blockedHomeRecommendationUPMIDsSubject = CurrentValueSubject<Set<Int64>, Never>([])
    @ObservationIgnored let homeNegativeFeedbackRevisionSubject = CurrentValueSubject<Int, Never>(0)
}

extension LibraryStore {
    var defaultCommentSort: CommentSort { contentFilterState.defaultCommentSort }
    var defaultCommentReplySort: CommentSort { contentFilterState.defaultCommentReplySort }
    var commentBodyCollapseLineLimit: Int { contentFilterState.commentBodyCollapseLineLimit }
    var commentInlineReplyExpandThreshold: Int { contentFilterState.commentInlineReplyExpandThreshold }
    var defaultCommentReplySheetViewMode: CommentReplySheetViewMode {
        contentFilterState.defaultCommentReplySheetViewMode
    }
    var recommendMinimumDurationSeconds: Int { contentFilterState.recommendMinimumDurationSeconds }
    var recommendMinimumViewCount: Int { contentFilterState.recommendMinimumViewCount }
    var recommendMinimumLikeRatioPercent: Int { contentFilterState.recommendMinimumLikeRatioPercent }
    var blockedRecommendKeywords: [String] { contentFilterState.blockedRecommendKeywords }
    var appliesRecommendFiltersToRelatedVideos: Bool { contentFilterState.appliesRecommendFiltersToRelatedVideos }
    var blockedHomeRecommendationUPNames: [String: String] { contentFilterState.blockedHomeRecommendationUPNames }

    var commentFilterPolicy: BiliCommentFilterPolicy {
        BiliCommentFilterPolicy(
            blocksGoodsComments: blocksGoodsComments, blocksPinnedLotteryComments: blocksPinnedLotteryComments,
            blocksAtOnlyComments: blocksAtOnlyComments, blockedAtMentionLimit: blockedCommentAtLimit,
            blockedKeywords: blockedCommentKeywords, blockedAuthorMIDs: blockedCommentAuthorMIDs)
    }

    func setBlocksAdDynamics(_ isEnabled: Bool) {
        store(
            contentFilterState, \.blocksAdDynamics, isEnabled, key: Self.blocksAdDynamicsKey,
            subject: contentFilterState.blocksAdDynamicsSubject)
    }
    func setBlocksGoodsDynamics(_ isEnabled: Bool) {
        store(
            contentFilterState, \.blocksGoodsDynamics, isEnabled, key: Self.blocksGoodsDynamicsKey,
            subject: contentFilterState.blocksGoodsDynamicsSubject)
    }
    func setBlocksGoodsComments(_ isEnabled: Bool) {
        store(
            contentFilterState, \.blocksGoodsComments, isEnabled, key: Self.blocksGoodsCommentsKey,
            subject: contentFilterState.blocksGoodsCommentsSubject)
    }
    func setBlocksPinnedLotteryComments(_ isEnabled: Bool) {
        store(
            contentFilterState, \.blocksPinnedLotteryComments, isEnabled, key: Self.blocksPinnedLotteryCommentsKey,
            subject: contentFilterState.blocksPinnedLotteryCommentsSubject)
    }
    func setBlocksAtOnlyComments(_ isEnabled: Bool) {
        store(
            contentFilterState, \.blocksAtOnlyComments, isEnabled, key: Self.blocksAtOnlyCommentsKey,
            subject: contentFilterState.blocksAtOnlyCommentsSubject)
    }
    func setBlockedCommentAtLimit(_ limit: Int) {
        store(
            contentFilterState, \.blockedCommentAtLimit,
            Self.normalizedRecommendFilterValue(limit, supportedValues: Self.supportedBlockedCommentAtLimits),
            key: Self.blockedCommentAtLimitKey, subject: contentFilterState.blockedCommentAtLimitSubject)
    }

    private func addKeyword(
        _ keyword: String, to keyPath: ReferenceWritableKeyPath<LibraryContentFilterState, [String]>,
        key: String, subject: CurrentValueSubject<[String], Never>? = nil
    ) {
        guard let normalized = keyword.trimmedNil else { return }
        let folded = Self.foldedKeywordKey(normalized)
        var updated = contentFilterState[keyPath: keyPath]
        guard !updated.contains(where: { Self.foldedKeywordKey($0) == folded }) else { return }
        updated.append(normalized)
        updateValue(contentFilterState, keyPath, updated, subject: subject)
        Self.persistStringArray(updated, forKey: key, in: userDefaults)
    }
    private func removeKeyword(
        _ keyword: String, from keyPath: ReferenceWritableKeyPath<LibraryContentFilterState, [String]>,
        key: String, subject: CurrentValueSubject<[String], Never>? = nil
    ) {
        let folded = Self.foldedKeywordKey(keyword)
        let current = contentFilterState[keyPath: keyPath]
        let updated = current.filter { Self.foldedKeywordKey($0) != folded }
        guard updated.count != current.count else { return }
        updateValue(contentFilterState, keyPath, updated, subject: subject)
        Self.persistStringArray(updated, forKey: key, in: userDefaults)
    }
    private func clearKeywords(
        _ keyPath: ReferenceWritableKeyPath<LibraryContentFilterState, [String]>,
        key: String, subject: CurrentValueSubject<[String], Never>? = nil
    ) {
        guard !contentFilterState[keyPath: keyPath].isEmpty else { return }
        updateValue(contentFilterState, keyPath, [], subject: subject)
        userDefaults.removeObject(forKey: key)
    }

    func addBlockedCommentKeyword(_ keyword: String) {
        addKeyword(
            keyword, to: \.blockedCommentKeywords, key: Self.blockedCommentKeywordsKey,
            subject: contentFilterState.blockedCommentKeywordsSubject)
    }
    func removeBlockedCommentKeyword(_ keyword: String) {
        removeKeyword(
            keyword, from: \.blockedCommentKeywords, key: Self.blockedCommentKeywordsKey,
            subject: contentFilterState.blockedCommentKeywordsSubject)
    }
    func clearBlockedCommentKeywords() {
        clearKeywords(
            \.blockedCommentKeywords, key: Self.blockedCommentKeywordsKey,
            subject: contentFilterState.blockedCommentKeywordsSubject)
    }
    func addBlockedCommentAuthorMID(_ mid: Int64) {
        guard mid > 0 else { return }
        var updated = contentFilterState.blockedCommentAuthorMIDs
        guard updated.insert(mid).inserted else { return }
        updateValue(
            contentFilterState, \.blockedCommentAuthorMIDs, updated,
            subject: contentFilterState.blockedCommentAuthorMIDsSubject)
        Self.persistStringArray(
            updated.sorted().map(String.init), forKey: Self.blockedCommentAuthorMIDsKey, in: userDefaults)
    }
    func removeBlockedCommentAuthorMID(_ mid: Int64) {
        var updated = contentFilterState.blockedCommentAuthorMIDs
        guard updated.remove(mid) != nil else { return }
        updateValue(
            contentFilterState, \.blockedCommentAuthorMIDs, updated,
            subject: contentFilterState.blockedCommentAuthorMIDsSubject)
        Self.persistStringArray(
            updated.sorted().map(String.init), forKey: Self.blockedCommentAuthorMIDsKey, in: userDefaults)
    }
    func syncBlockedCommentAuthorMIDs(_ mids: Set<Int64>) {
        let valid = Set(mids.filter { $0 > 0 })
        guard valid != blockedCommentAuthorMIDs else { return }
        updateValue(
            contentFilterState, \.blockedCommentAuthorMIDs, valid,
            subject: contentFilterState.blockedCommentAuthorMIDsSubject)
        Self.persistStringArray(
            valid.sorted().map(String.init), forKey: Self.blockedCommentAuthorMIDsKey, in: userDefaults)
    }
    func setDefaultCommentSort(_ sort: CommentSort) {
        storeRaw(contentFilterState, \.defaultCommentSort, sort, key: Self.defaultCommentSortKey)
    }
    func setDefaultCommentReplySort(_ sort: CommentSort) {
        storeRaw(contentFilterState, \.defaultCommentReplySort, sort, key: Self.defaultCommentReplySortKey)
    }
    func setCommentBodyCollapseLineLimit(_ lineLimit: Int) {
        store(
            contentFilterState, \.commentBodyCollapseLineLimit, Self.normalizedCommentCollapseLineLimit(lineLimit),
            key: Self.commentBodyCollapseLineLimitKey)
    }
    func setCommentInlineReplyExpandThreshold(_ threshold: Int) {
        store(
            contentFilterState, \.commentInlineReplyExpandThreshold,
            CommentInlineReplyExpandPolicy.normalizedThreshold(threshold),
            key: Self.commentInlineReplyExpandThresholdKey)
    }
    func setDefaultCommentReplySheetViewMode(_ mode: CommentReplySheetViewMode) {
        storeRaw(
            contentFilterState, \.defaultCommentReplySheetViewMode, mode, key: Self.defaultCommentReplySheetViewModeKey)
    }
    func setBlocksChargingVideos(_ isEnabled: Bool) {
        store(
            contentFilterState, \.blocksChargingVideos, isEnabled, key: Self.blocksChargingVideosKey,
            subject: contentFilterState.blocksChargingVideosSubject)
    }
    func addBlockedDynamicKeyword(_ keyword: String) {
        addKeyword(
            keyword, to: \.blockedDynamicKeywords, key: Self.blockedDynamicKeywordsKey,
            subject: contentFilterState.blockedDynamicKeywordsSubject)
    }
    func removeBlockedDynamicKeyword(_ keyword: String) {
        removeKeyword(
            keyword, from: \.blockedDynamicKeywords, key: Self.blockedDynamicKeywordsKey,
            subject: contentFilterState.blockedDynamicKeywordsSubject)
    }
    func clearBlockedDynamicKeywords() {
        clearKeywords(
            \.blockedDynamicKeywords, key: Self.blockedDynamicKeywordsKey,
            subject: contentFilterState.blockedDynamicKeywordsSubject)
    }
    func setRecommendMinimumDurationSeconds(_ seconds: Int) {
        store(
            contentFilterState, \.recommendMinimumDurationSeconds,
            Self.normalizedRecommendFilterValue(seconds, supportedValues: Self.supportedRecommendMinimumDurations),
            key: Self.recommendMinimumDurationSecondsKey)
    }
    func setRecommendMinimumViewCount(_ count: Int) {
        store(
            contentFilterState, \.recommendMinimumViewCount,
            Self.normalizedRecommendFilterValue(count, supportedValues: Self.supportedRecommendMinimumViews),
            key: Self.recommendMinimumViewCountKey)
    }
    func setRecommendMinimumLikeRatioPercent(_ percent: Int) {
        store(
            contentFilterState, \.recommendMinimumLikeRatioPercent,
            Self.normalizedRecommendFilterValue(percent, supportedValues: Self.supportedRecommendMinimumLikeRatios),
            key: Self.recommendMinimumLikeRatioPercentKey)
    }
    func setAppliesRecommendFiltersToRelatedVideos(_ isEnabled: Bool) {
        store(
            contentFilterState, \.appliesRecommendFiltersToRelatedVideos, isEnabled,
            key: Self.appliesRecommendFiltersToRelatedVideosKey)
    }
    func addBlockedRecommendKeyword(_ keyword: String) {
        addKeyword(keyword, to: \.blockedRecommendKeywords, key: Self.blockedRecommendKeywordsKey)
    }
    func removeBlockedRecommendKeyword(_ keyword: String) {
        removeKeyword(keyword, from: \.blockedRecommendKeywords, key: Self.blockedRecommendKeywordsKey)
    }
    func clearBlockedRecommendKeywords() {
        clearKeywords(\.blockedRecommendKeywords, key: Self.blockedRecommendKeywordsKey)
    }
    func blockHomeRecommendationUP(mid: Int64, name: String? = nil) {
        guard mid > 0 else { return }
        if let name = name?.trimmedNil, name != "Unknown" {
            var updatedNames = contentFilterState.blockedHomeRecommendationUPNames
            updatedNames[String(mid)] = name
            updateValue(contentFilterState, \.blockedHomeRecommendationUPNames, updatedNames)
        }
        var updatedMIDs = contentFilterState.blockedHomeRecommendationUPMIDs
        updatedMIDs.insert(mid)
        updateValue(
            contentFilterState, \.blockedHomeRecommendationUPMIDs, updatedMIDs,
            subject: contentFilterState.blockedHomeRecommendationUPMIDsSubject)
        persistBlockedHomeRecommendationUPs()
    }
    func updateBlockedHomeRecommendationUPName(mid: Int64, name: String) {
        guard blockedHomeRecommendationUPMIDs.contains(mid), let trimmed = name.trimmedNil, trimmed != "Unknown" else {
            return
        }
        var updatedNames = contentFilterState.blockedHomeRecommendationUPNames
        updatedNames[String(mid)] = trimmed
        updateValue(contentFilterState, \.blockedHomeRecommendationUPNames, updatedNames)
        persistBlockedHomeRecommendationUPs()
    }
    func unblockHomeRecommendationUP(mid: Int64) {
        var updatedMIDs = contentFilterState.blockedHomeRecommendationUPMIDs
        guard updatedMIDs.remove(mid) != nil else { return }
        updateValue(
            contentFilterState, \.blockedHomeRecommendationUPMIDs, updatedMIDs,
            subject: contentFilterState.blockedHomeRecommendationUPMIDsSubject)
        var updatedNames = contentFilterState.blockedHomeRecommendationUPNames
        updatedNames.removeValue(forKey: String(mid))
        updateValue(contentFilterState, \.blockedHomeRecommendationUPNames, updatedNames)
        persistBlockedHomeRecommendationUPs()
    }
    func containsBlockedHomeRecommendationUP(mid: Int64) -> Bool { blockedHomeRecommendationUPMIDs.contains(mid) }
    private func persistBlockedHomeRecommendationUPs() {
        userDefaults.set(blockedHomeRecommendationUPNames, forKey: Self.blockedHomeRecommendationUPNamesKey)
        userDefaults.set(
            blockedHomeRecommendationUPMIDs.sorted().map(String.init), forKey: Self.blockedHomeRecommendationUPMIDsKey)
    }

    static let hiddenHomeRecommendationTTL: TimeInterval = 30 * 24 * 60 * 60
    static let hiddenHomeRecommendationMaxCountPerAccount = 500
    static let hiddenHomeRecommendationMaxAccountBuckets = 8

    nonisolated struct HomeHiddenRecommendationEntry: Codable, Equatable, Sendable {
        let id: String
        let hiddenAt: Date
    }

    static func normalizedHiddenHomeRecommendationBucketKey(for accountIdentity: String) -> String {
        let base = accountIdentity.split(separator: "|", maxSplits: 1).first.map(String.init) ?? accountIdentity
        return base.trimmedNil ?? "default"
    }

    func hiddenHomeRecommendationIDs(for accountIdentity: String, now: Date = Date()) -> Set<String> {
        let bucketKey = Self.normalizedHiddenHomeRecommendationBucketKey(for: accountIdentity)
        let (buckets, didPrune) = loadPrunedHiddenHomeRecommendationBuckets(now: now)
        if didPrune { persistHiddenHomeRecommendationBuckets(buckets) }
        return Set((buckets[bucketKey] ?? []).map(\.id))
    }

    func hideHomeRecommendation(id: String, for accountIdentity: String, now: Date = Date()) {
        guard let normalizedID = id.trimmedNil else { return }
        let bucketKey = Self.normalizedHiddenHomeRecommendationBucketKey(for: accountIdentity)
        var (buckets, _) = loadPrunedHiddenHomeRecommendationBuckets(now: now)
        var entries = (buckets[bucketKey] ?? []).filter { $0.id != normalizedID }
        entries.append(HomeHiddenRecommendationEntry(id: normalizedID, hiddenAt: now))
        if entries.count > Self.hiddenHomeRecommendationMaxCountPerAccount {
            entries = Array(entries.suffix(Self.hiddenHomeRecommendationMaxCountPerAccount))
        }
        buckets[bucketKey] = entries
        if buckets.count > Self.hiddenHomeRecommendationMaxAccountBuckets {
            let keepKeys = Set(
                buckets.sorted { ($0.value.last?.hiddenAt ?? .distantPast) > ($1.value.last?.hiddenAt ?? .distantPast) }
                    .prefix(Self.hiddenHomeRecommendationMaxAccountBuckets)
                    .map(\.key))
            buckets = buckets.filter { keepKeys.contains($0.key) }
        }
        persistHiddenHomeRecommendationBuckets(buckets)
    }

    func unhideHomeRecommendation(id: String, for accountIdentity: String, now: Date = Date()) {
        guard let normalizedID = id.trimmedNil else { return }
        let bucketKey = Self.normalizedHiddenHomeRecommendationBucketKey(for: accountIdentity)
        var (buckets, didPrune) = loadPrunedHiddenHomeRecommendationBuckets(now: now)
        let beforeCount = buckets[bucketKey]?.count ?? 0
        let filtered = (buckets[bucketKey] ?? []).filter { $0.id != normalizedID }
        guard filtered.count != beforeCount || didPrune else { return }
        if filtered.isEmpty {
            buckets.removeValue(forKey: bucketKey)
        } else {
            buckets[bucketKey] = filtered
        }
        persistHiddenHomeRecommendationBuckets(buckets)
    }

    private func loadPrunedHiddenHomeRecommendationBuckets(now: Date)
        -> ([String: [HomeHiddenRecommendationEntry]], Bool)
    {
        guard let data = userDefaults.data(forKey: Self.hiddenHomeRecommendationEntriesKey),
            let decoded = try? JSONDecoder.bili.decode([String: [HomeHiddenRecommendationEntry]].self, from: data)
        else { return ([:], false) }
        var pruned: [String: [HomeHiddenRecommendationEntry]] = [:]
        var changed = false
        for (bucketKey, entries) in decoded {
            let valid = entries.filter { entry in
                !entry.id.isEmpty && now.timeIntervalSince(entry.hiddenAt) < Self.hiddenHomeRecommendationTTL
            }
            let capped =
                valid.count > Self.hiddenHomeRecommendationMaxCountPerAccount
                ? Array(valid.suffix(Self.hiddenHomeRecommendationMaxCountPerAccount))
                : valid
            if capped.count != entries.count { changed = true }
            if !capped.isEmpty {
                pruned[bucketKey] = capped
            } else {
                changed = true
            }
        }
        return (pruned, changed)
    }

    private func persistHiddenHomeRecommendationBuckets(_ buckets: [String: [HomeHiddenRecommendationEntry]]) {
        if buckets.isEmpty {
            userDefaults.removeObject(forKey: Self.hiddenHomeRecommendationEntriesKey)
        } else if let data = try? JSONEncoder.bili.encode(buckets) {
            userDefaults.set(data, forKey: Self.hiddenHomeRecommendationEntriesKey)
        }
    }

    static let softHiddenHomeRecommendationUploaderTTL: TimeInterval = 14 * 24 * 60 * 60
    static let softHiddenHomeRecommendationRegionTTL: TimeInterval = 7 * 24 * 60 * 60
    static let softHiddenHomeRecommendationMaxUploadersPerAccount = 200
    static let softHiddenHomeRecommendationMaxRegionsPerAccount = 100

    nonisolated struct HomeSoftHiddenUploaderEntry: Codable, Equatable, Sendable {
        let mid: Int64
        let name: String?
        let hiddenAt: Date
    }

    nonisolated struct HomeSoftHiddenRegionEntry: Codable, Equatable, Sendable {
        let rid: Int
        let name: String?
        let hiddenAt: Date
    }

    nonisolated struct HomeSoftHiddenFilterBucket: Codable, Equatable, Sendable {
        var uploaders: [HomeSoftHiddenUploaderEntry]
        var regions: [HomeSoftHiddenRegionEntry]
        var latestDate: Date {
            max(uploaders.last?.hiddenAt ?? .distantPast, regions.last?.hiddenAt ?? .distantPast)
        }
        var isEmpty: Bool { uploaders.isEmpty && regions.isEmpty }
    }

    var homeNegativeFeedbackRevisionPublisher: AnyPublisher<Int, Never> {
        contentFilterState.homeNegativeFeedbackRevisionSubject.eraseToAnyPublisher()
    }

    func softHiddenHomeRecommendationFilters(for accountIdentity: String, now: Date = Date()) -> (
        uploaderMIDs: Set<Int64>, regionIDs: Set<Int>
    ) {
        let bucketKey = Self.normalizedHiddenHomeRecommendationBucketKey(for: accountIdentity)
        let (buckets, didPrune) = loadPrunedSoftHiddenFilterBuckets(now: now)
        if didPrune { persistSoftHiddenFilterBuckets(buckets) }
        guard let bucket = buckets[bucketKey] else { return ([], []) }
        return (Set(bucket.uploaders.map(\.mid)), Set(bucket.regions.map(\.rid)))
    }

    @discardableResult
    func softHideHomeRecommendationUploader(
        mid: Int64, name: String?, for accountIdentity: String, now: Date = Date()
    ) -> Bool {
        guard mid > 0 else { return false }
        let bucketKey = Self.normalizedHiddenHomeRecommendationBucketKey(for: accountIdentity)
        var (buckets, _) = loadPrunedSoftHiddenFilterBuckets(now: now)
        var bucket = buckets[bucketKey] ?? HomeSoftHiddenFilterBucket(uploaders: [], regions: [])
        let alreadyPresent = bucket.uploaders.contains { $0.mid == mid }
        bucket.uploaders.removeAll { $0.mid == mid }
        bucket.uploaders.append(HomeSoftHiddenUploaderEntry(mid: mid, name: name?.trimmedNil, hiddenAt: now))
        if bucket.uploaders.count > Self.softHiddenHomeRecommendationMaxUploadersPerAccount {
            bucket.uploaders = Array(bucket.uploaders.suffix(Self.softHiddenHomeRecommendationMaxUploadersPerAccount))
        }
        buckets[bucketKey] = bucket
        buckets = cappedSoftHiddenFilterBuckets(buckets)
        persistSoftHiddenFilterBuckets(buckets)
        bumpHomeNegativeFeedbackRevision()
        return !alreadyPresent
    }

    func removeSoftHiddenHomeRecommendationUploader(mid: Int64, for accountIdentity: String, now: Date = Date()) {
        guard mid > 0 else { return }
        let bucketKey = Self.normalizedHiddenHomeRecommendationBucketKey(for: accountIdentity)
        var (buckets, didPrune) = loadPrunedSoftHiddenFilterBuckets(now: now)
        guard var bucket = buckets[bucketKey] else {
            if didPrune { persistSoftHiddenFilterBuckets(buckets) }
            return
        }
        let beforeCount = bucket.uploaders.count
        bucket.uploaders.removeAll { $0.mid == mid }
        guard bucket.uploaders.count != beforeCount || didPrune else { return }
        if bucket.isEmpty {
            buckets.removeValue(forKey: bucketKey)
        } else {
            buckets[bucketKey] = bucket
        }
        persistSoftHiddenFilterBuckets(buckets)
        bumpHomeNegativeFeedbackRevision()
    }

    @discardableResult
    func softHideHomeRecommendationRegion(
        rid: Int, name: String?, for accountIdentity: String, now: Date = Date()
    ) -> Bool {
        guard rid > 0 else { return false }
        let bucketKey = Self.normalizedHiddenHomeRecommendationBucketKey(for: accountIdentity)
        var (buckets, _) = loadPrunedSoftHiddenFilterBuckets(now: now)
        var bucket = buckets[bucketKey] ?? HomeSoftHiddenFilterBucket(uploaders: [], regions: [])
        let alreadyPresent = bucket.regions.contains { $0.rid == rid }
        bucket.regions.removeAll { $0.rid == rid }
        bucket.regions.append(HomeSoftHiddenRegionEntry(rid: rid, name: name?.trimmedNil, hiddenAt: now))
        if bucket.regions.count > Self.softHiddenHomeRecommendationMaxRegionsPerAccount {
            bucket.regions = Array(bucket.regions.suffix(Self.softHiddenHomeRecommendationMaxRegionsPerAccount))
        }
        buckets[bucketKey] = bucket
        buckets = cappedSoftHiddenFilterBuckets(buckets)
        persistSoftHiddenFilterBuckets(buckets)
        bumpHomeNegativeFeedbackRevision()
        return !alreadyPresent
    }

    func removeSoftHiddenHomeRecommendationRegion(rid: Int, for accountIdentity: String, now: Date = Date()) {
        guard rid > 0 else { return }
        let bucketKey = Self.normalizedHiddenHomeRecommendationBucketKey(for: accountIdentity)
        var (buckets, didPrune) = loadPrunedSoftHiddenFilterBuckets(now: now)
        guard var bucket = buckets[bucketKey] else {
            if didPrune { persistSoftHiddenFilterBuckets(buckets) }
            return
        }
        let beforeCount = bucket.regions.count
        bucket.regions.removeAll { $0.rid == rid }
        guard bucket.regions.count != beforeCount || didPrune else { return }
        if bucket.isEmpty {
            buckets.removeValue(forKey: bucketKey)
        } else {
            buckets[bucketKey] = bucket
        }
        persistSoftHiddenFilterBuckets(buckets)
        bumpHomeNegativeFeedbackRevision()
    }

    func homeNegativeFeedbackFilterSummary(for accountIdentity: String, now: Date = Date()) -> (
        hiddenVideoCount: Int, softHiddenUploaderCount: Int, softHiddenRegionCount: Int
    ) {
        let hiddenCount = hiddenHomeRecommendationIDs(for: accountIdentity, now: now).count
        let soft = softHiddenHomeRecommendationFilters(for: accountIdentity, now: now)
        return (hiddenCount, soft.uploaderMIDs.count, soft.regionIDs.count)
    }

    func clearHomeNegativeFeedbackFilters(for accountIdentity: String, now: Date = Date()) {
        let bucketKey = Self.normalizedHiddenHomeRecommendationBucketKey(for: accountIdentity)
        var (hiddenBuckets, _) = loadPrunedHiddenHomeRecommendationBuckets(now: now)
        hiddenBuckets.removeValue(forKey: bucketKey)
        persistHiddenHomeRecommendationBuckets(hiddenBuckets)

        var (softBuckets, _) = loadPrunedSoftHiddenFilterBuckets(now: now)
        softBuckets.removeValue(forKey: bucketKey)
        persistSoftHiddenFilterBuckets(softBuckets)
        bumpHomeNegativeFeedbackRevision()
    }

    private func bumpHomeNegativeFeedbackRevision() {
        let next = contentFilterState.homeNegativeFeedbackRevisionSubject.value &+ 1
        contentFilterState.homeNegativeFeedbackRevisionSubject.send(next)
    }

    private func cappedSoftHiddenFilterBuckets(_ buckets: [String: HomeSoftHiddenFilterBucket])
        -> [String: HomeSoftHiddenFilterBucket]
    {
        guard buckets.count > Self.hiddenHomeRecommendationMaxAccountBuckets else { return buckets }
        let keepKeys = Set(
            buckets.sorted { $0.value.latestDate > $1.value.latestDate }
                .prefix(Self.hiddenHomeRecommendationMaxAccountBuckets)
                .map(\.key))
        return buckets.filter { keepKeys.contains($0.key) }
    }

    private func loadPrunedSoftHiddenFilterBuckets(now: Date)
        -> ([String: HomeSoftHiddenFilterBucket], Bool)
    {
        guard let data = userDefaults.data(forKey: Self.softHiddenHomeRecommendationFiltersKey),
            let decoded = try? JSONDecoder.bili.decode([String: HomeSoftHiddenFilterBucket].self, from: data)
        else { return ([:], false) }
        var pruned: [String: HomeSoftHiddenFilterBucket] = [:]
        var changed = false
        for (bucketKey, bucket) in decoded {
            let validUploaders = bucket.uploaders.filter {
                $0.mid > 0 && now.timeIntervalSince($0.hiddenAt) < Self.softHiddenHomeRecommendationUploaderTTL
            }
            let cappedUploaders =
                validUploaders.count > Self.softHiddenHomeRecommendationMaxUploadersPerAccount
                ? Array(validUploaders.suffix(Self.softHiddenHomeRecommendationMaxUploadersPerAccount))
                : validUploaders
            let validRegions = bucket.regions.filter {
                $0.rid > 0 && now.timeIntervalSince($0.hiddenAt) < Self.softHiddenHomeRecommendationRegionTTL
            }
            let cappedRegions =
                validRegions.count > Self.softHiddenHomeRecommendationMaxRegionsPerAccount
                ? Array(validRegions.suffix(Self.softHiddenHomeRecommendationMaxRegionsPerAccount))
                : validRegions
            if cappedUploaders.count != bucket.uploaders.count || cappedRegions.count != bucket.regions.count {
                changed = true
            }
            let next = HomeSoftHiddenFilterBucket(uploaders: cappedUploaders, regions: cappedRegions)
            if !next.isEmpty {
                pruned[bucketKey] = next
            } else {
                changed = true
            }
        }
        return (pruned, changed)
    }

    private func persistSoftHiddenFilterBuckets(_ buckets: [String: HomeSoftHiddenFilterBucket]) {
        if buckets.isEmpty {
            userDefaults.removeObject(forKey: Self.softHiddenHomeRecommendationFiltersKey)
        } else if let data = try? JSONEncoder.bili.encode(buckets) {
            userDefaults.set(data, forKey: Self.softHiddenHomeRecommendationFiltersKey)
        }
    }
}
