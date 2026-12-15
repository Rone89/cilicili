import Foundation

nonisolated struct DailyPicksScoringConfiguration: Equatable, Sendable {
    static let defaultItemsPerRegion = 3
    static let validItemsPerRegionRange = 2...5

    let todayPickCount: Int
    let maxRegionSections: Int
    let itemsPerRegion: Int
    let maxTodayPerRegion: Int
    let maxTodayPerOwner: Int
    let maxSectionPerOwner: Int

    init(
        todayPickCount: Int = 6,
        maxRegionSections: Int = 5,
        itemsPerRegion: Int = Self.defaultItemsPerRegion,
        maxTodayPerRegion: Int = 2,
        maxTodayPerOwner: Int = 1,
        maxSectionPerOwner: Int = 1
    ) {
        self.todayPickCount = max(1, todayPickCount)
        self.maxRegionSections = max(1, maxRegionSections)
        self.itemsPerRegion = Self.clampedItemsPerRegion(itemsPerRegion)
        self.maxTodayPerRegion = max(1, maxTodayPerRegion)
        self.maxTodayPerOwner = max(1, maxTodayPerOwner)
        self.maxSectionPerOwner = max(1, maxSectionPerOwner)
    }

    static func clampedItemsPerRegion(_ raw: Int) -> Int {
        min(max(raw, validItemsPerRegionRange.lowerBound), validItemsPerRegionRange.upperBound)
    }
}

nonisolated struct DailyPicksInterestProfile: Equatable, Sendable {
    /// Normalized 0...1 affinity per primary region ID.
    let regionWeights: [Int: Double]
    /// Normalized 0...1 affinity per UP mid.
    let ownerWeights: [Int: Double]
    /// Explicitly followed UP mids.
    let followedOwnerMIDs: Set<Int>
    /// Normalized 0...1 affinity per extracted keyword token.
    let keywordWeights: [String: Double]
    /// Videos already watched/seen by the user (excluded from recommendations).
    let watchedBVIDs: Set<String>
    /// Median preferred video duration (seconds) derived from engaged history/favorites.
    let preferredDurationSeconds: Int?
    /// Summary surfaced in the Daily Picks header.
    let summary: DailyPicksProfileSummary

    static let empty = DailyPicksInterestProfile(
        regionWeights: [:], ownerWeights: [:], followedOwnerMIDs: [], keywordWeights: [:], watchedBVIDs: [],
        preferredDurationSeconds: nil,
        summary: DailyPicksProfileSummary(
            historySampleCount: 0, favoriteCount: 0, watchLaterCount: 0, followingCount: 0, topRegionTitles: [],
            preferredDurationSeconds: nil))

    /// Top primary region IDs suitable for fetching regional charts, falling back to cold-start regions.
    func topRankingRegionIDs(limit: Int = 4) -> [Int] {
        let ranked = regionWeights
            .filter { $0.key > 0 && DailyPicksRegion.primary(for: $0.key)?.supportsRankingChart == true }
            .sorted { lhs, rhs in
                if abs(lhs.value - rhs.value) > 0.0001 { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .map(\.key)
        var result: [Int] = []
        for id in ranked where result.count < limit && !result.contains(id) {
            result.append(id)
        }
        for fallback in DailyPicksRegion.coldStartRankingRegionIDs where result.count < limit && !result.contains(fallback) {
            result.append(fallback)
        }
        return result
    }
}

nonisolated enum DailyPicksProfileBuilder {
    private static let historyLookbackSeconds: TimeInterval = 90 * 24 * 3600
    private static let historyHalfLifeDays: Double = 14.0
    private static let stopWords: Set<String> = [
        "的", "了", "是", "在", "我", "有", "和", "就", "不", "人", "都", "一", "一个", "上", "也", "很", "到",
        "说", "要", "去", "你", "会", "着", "没有", "看", "好", "自己", "这", "怎么", "什么", "为什么", "真的",
        "视频", "合集", "完整版", "官方", "最新", "第", "集", "期", "篇", "全", "超", "大", "小", "新",
    ]

    static func build(
        from signals: [DailyPicksSignalEntry],
        extraWatchedBVIDs: Set<String> = [],
        now: Date = Date()
    ) -> DailyPicksInterestProfile {
        var rawRegionScores: [Int: Double] = [:]
        var rawOwnerScores: [Int: Double] = [:]
        var rawKeywordScores: [String: Double] = [:]
        var followedOwnerMIDs: Set<Int> = []
        var watchedBVIDs = extraWatchedBVIDs
        var engagedDurations: [Int] = []

        var historyCount = 0
        var favoriteCount = 0
        var watchLaterCount = 0
        var followingCount = 0

        for signal in signals {
            let ageSeconds = max(0, now.timeIntervalSince(signal.timestamp))
            let ageDays = ageSeconds / 86_400.0
            let weight: Double

            switch signal.kind {
            case .history:
                if let bvid = normalizedBVID(signal.bvid) {
                    watchedBVIDs.insert(bvid)
                }
                guard ageSeconds <= historyLookbackSeconds else { continue }
                historyCount += 1
                let recencyDecay = pow(0.5, ageDays / historyHalfLifeDays)
                let recentWeekBoost = ageDays <= 7.0 ? 1.35 : 1.0
                let completionFactor = completionWeight(for: signal.completionRatio)
                weight = 1.0 * recencyDecay * recentWeekBoost * completionFactor
                if let duration = signal.duration, duration >= 30, duration <= 7200,
                    (signal.completionRatio ?? 0.5) >= 0.35
                {
                    engagedDurations.append(duration)
                }
            case .favorite:
                favoriteCount += 1
                let favDecay = pow(0.5, min(ageDays, 180) / 45.0)
                weight = 1.45 * max(favDecay, 0.35)
                if let duration = signal.duration, duration >= 30, duration <= 7200 {
                    engagedDurations.append(duration)
                }
            case .watchLater:
                watchLaterCount += 1
                weight = 1.15
                if let duration = signal.duration, duration >= 30, duration <= 7200 {
                    engagedDurations.append(duration)
                }
            case .following:
                followingCount += 1
                weight = 0.85
                if let mid = signal.ownerMID, mid > 0 {
                    followedOwnerMIDs.insert(mid)
                }
            }

            let region = DailyPicksRegion.resolve(tid: signal.tid, tname: signal.tname)
            if region.id > 0 {
                rawRegionScores[region.id, default: 0] += weight
            }
            if let mid = signal.ownerMID, mid > 0 {
                rawOwnerScores[mid, default: 0] += weight * (signal.kind == .following ? 1.2 : 1.0)
            }
            if signal.kind != .following {
                for token in extractKeywords(from: signal.title) {
                    rawKeywordScores[token, default: 0] += weight * 0.45
                }
            }
        }

        let normalizedRegions = normalize(rawRegionScores)
        let normalizedOwners = normalize(rawOwnerScores)
        let normalizedKeywords = normalize(topEntries(rawKeywordScores, limit: 80))

        let preferredDuration: Int?
        if engagedDurations.count >= 3 {
            let sorted = engagedDurations.sorted()
            preferredDuration = sorted[sorted.count / 2]
        } else {
            preferredDuration = nil
        }

        let topRegionTitles = normalizedRegions
            .sorted { lhs, rhs in
                if abs(lhs.value - rhs.value) > 0.0001 { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(3)
            .compactMap { DailyPicksRegion.primary(for: $0.key)?.title }

        let summary = DailyPicksProfileSummary(
            historySampleCount: historyCount,
            favoriteCount: favoriteCount,
            watchLaterCount: watchLaterCount,
            followingCount: followingCount,
            topRegionTitles: topRegionTitles,
            preferredDurationSeconds: preferredDuration)

        return DailyPicksInterestProfile(
            regionWeights: normalizedRegions,
            ownerWeights: normalizedOwners,
            followedOwnerMIDs: followedOwnerMIDs,
            keywordWeights: normalizedKeywords,
            watchedBVIDs: watchedBVIDs,
            preferredDurationSeconds: preferredDuration,
            summary: summary)
    }

    static func extractKeywords(from title: String) -> [String] {
        let cleaned = title.replacingOccurrences(
            of: #"[\[\]【】（）()《》<>「」『』·•,，.。!！?？:：;；/|\\\-—_~]+"#,
            with: " ",
            options: .regularExpression)
        var tokens: [String] = []
        var seen = Set<String>()

        // Capture bracketed topic markers and Latin/numeric tokens (e.g. iOS, Swift, GTA6, 4K) plus CJK phrases.
        for rawPart in cleaned.split(whereSeparator: \.isWhitespace) {
            let part = String(rawPart).trimmingCharacters(in: .whitespacesAndNewlines)
            guard part.count >= 2 else { continue }
            let lower = part.lowercased()
            if part.allSatisfy({ $0.isASCII }) {
                if lower.count >= 2, lower.count <= 18, !lower.allSatisfy(\.isNumber),
                    seen.insert(lower).inserted
                {
                    tokens.append(lower)
                }
            } else {
                // Keep concise CJK segments (2...6 chars) as topic hints without over-splitting.
                if part.count <= 6, !stopWords.contains(part), seen.insert(part).inserted {
                    tokens.append(part)
                } else {
                    let chars = Array(part)
                    if chars.count >= 4 {
                        let prefix = String(chars.prefix(3))
                        let suffix = String(chars.suffix(3))
                        if !stopWords.contains(prefix), seen.insert(prefix).inserted { tokens.append(prefix) }
                        if !stopWords.contains(suffix), seen.insert(suffix).inserted { tokens.append(suffix) }
                    }
                }
            }
            if tokens.count >= 8 { break }
        }
        return tokens
    }

    private static func completionWeight(for ratio: Double?) -> Double {
        guard let ratio else { return 0.9 }
        if ratio >= 0.75 { return 1.35 }
        if ratio >= 0.45 { return 1.15 }
        if ratio >= 0.20 { return 0.90 }
        return 0.45
    }

    private static func normalize<K: Hashable>(_ raw: [K: Double]) -> [K: Double] {
        guard let maxValue = raw.values.max(), maxValue > 0 else { return [:] }
        return raw.mapValues { min(max($0 / maxValue, 0), 1) }
    }

    private static func topEntries(_ raw: [String: Double], limit: Int) -> [String: Double] {
        guard raw.count > limit else { return raw }
        let kept = raw.sorted { lhs, rhs in
            if abs(lhs.value - rhs.value) > 0.0001 { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }.prefix(limit)
        return Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
    }

    private static func normalizedBVID(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

nonisolated enum DailyPicksScoringEngine {
    static func deduplicate(_ candidates: [DailyPicksCandidate]) -> [DailyPicksCandidate] {
        var mergedByBVID: [String: DailyPicksCandidate] = [:]
        var orderedKeys: [String] = []
        for candidate in candidates {
            let bvid = candidate.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bvid.isEmpty else { continue }
            if let existing = mergedByBVID[bvid] {
                mergedByBVID[bvid] = existing.merged(with: candidate)
            } else {
                mergedByBVID[bvid] = candidate
                orderedKeys.append(bvid)
            }
        }
        return orderedKeys.compactMap { mergedByBVID[$0] }
    }

    static func generateSnapshot(
        dayKey: String,
        accountMID: Int?,
        isSignedIn: Bool,
        candidates: [DailyPicksCandidate],
        profile: DailyPicksInterestProfile,
        blockedOwnerMIDs: Set<Int64> = [],
        negativeFeedback: DailyPicksNegativeFeedback = .empty,
        excludedBVIDs: Set<String> = [],
        previousBatchIndex: Int = 0,
        degradedSources: [String] = [],
        configuration: DailyPicksScoringConfiguration = DailyPicksScoringConfiguration(),
        now: Date = Date()
    ) -> DailyPicksSnapshot {
        let deduped = deduplicate(candidates)
        let dislikedBVIDs = negativeFeedback.dislikedBVIDSet
        let eligible = deduped.filter { candidate in
            let bvid = candidate.bvid
            guard !bvid.isEmpty, !candidate.video.isChargingExclusive else { return false }
            if profile.watchedBVIDs.contains(bvid) { return false }
            if dislikedBVIDs.contains(bvid) { return false }
            if excludedBVIDs.contains(bvid) { return false }
            if let mid = candidate.video.ownerMID, mid > 0, blockedOwnerMIDs.contains(Int64(mid)) {
                return false
            }
            return true
        }

        let scored: [DailyPicksScoredVideo] = eligible
            .map { scoreCandidate($0, profile: profile, negativeFeedback: negativeFeedback, now: now) }
            .sorted { lhs, rhs in
                if abs(lhs.score - rhs.score) > 0.0001 { return lhs.score > rhs.score }
                return lhs.video.bvid < rhs.video.bvid
            }

        // 1. Select global 「今日必看」 with cross-region & per-owner diversity constraints.
        var todayPicks: [DailyPicksScoredVideo] = []
        var todayBVIDs: Set<String> = []
        var todayRegionCounts: [Int: Int] = [:]
        var todayOwnerCounts: [Int: Int] = [:]

        for item in scored {
            guard todayPicks.count < configuration.todayPickCount else { break }
            if item.primaryRegionID > 0,
                todayRegionCounts[item.primaryRegionID, default: 0] >= configuration.maxTodayPerRegion
            {
                continue
            }
            if let mid = item.video.ownerMID, mid > 0,
                todayOwnerCounts[mid, default: 0] >= configuration.maxTodayPerOwner
            {
                continue
            }
            todayPicks.append(item)
            todayBVIDs.insert(item.video.bvid)
            if item.primaryRegionID > 0 {
                todayRegionCounts[item.primaryRegionID, default: 0] += 1
            }
            if let mid = item.video.ownerMID, mid > 0 {
                todayOwnerCounts[mid, default: 0] += 1
            }
        }

        // Relax diversity slightly if very few candidates remain so the hero board stays populated.
        if todayPicks.count < configuration.todayPickCount {
            for item in scored where !todayBVIDs.contains(item.video.bvid) {
                guard todayPicks.count < configuration.todayPickCount else { break }
                todayPicks.append(item)
                todayBVIDs.insert(item.video.bvid)
            }
        }

        // 2. Group remaining candidates into primary region sections ranked by user affinity.
        let remainingAfterToday = scored.filter { !todayBVIDs.contains($0.video.bvid) && $0.primaryRegionID > 0 }
        let groupedByRegion = Dictionary(grouping: remainingAfterToday, by: \.primaryRegionID)

        let sortedRegionIDs = groupedByRegion.keys.sorted { lhs, rhs in
            let lhsAffinity = (profile.regionWeights[lhs] ?? 0) - (negativeFeedback.penalizedRegionWeights[lhs] ?? 0)
            let rhsAffinity = (profile.regionWeights[rhs] ?? 0) - (negativeFeedback.penalizedRegionWeights[rhs] ?? 0)
            if abs(lhsAffinity - rhsAffinity) > 0.0001 { return lhsAffinity > rhsAffinity }
            let lhsTopScore = groupedByRegion[lhs]?.first?.score ?? 0
            let rhsTopScore = groupedByRegion[rhs]?.first?.score ?? 0
            if abs(lhsTopScore - rhsTopScore) > 0.0001 { return lhsTopScore > rhsTopScore }
            return lhs < rhs
        }

        var sections: [DailyPicksSection] = []
        var sectionUsedBVIDs: Set<String> = []
        let nonSuppressedRegionIDs = sortedRegionIDs.filter { (negativeFeedback.penalizedRegionWeights[$0] ?? 0) < 1.25 }
        let orderedSectionCandidates =
            nonSuppressedRegionIDs.count >= 2 ? nonSuppressedRegionIDs : sortedRegionIDs

        for regionID in orderedSectionCandidates {
            guard sections.count < configuration.maxRegionSections else { break }
            guard let region = DailyPicksRegion.primary(for: regionID),
                let pool = groupedByRegion[regionID],
                pool.count >= 2
            else { continue }

            var chosen: [DailyPicksScoredVideo] = []
            var ownerCounts: [Int: Int] = [:]
            for item in pool {
                guard chosen.count < configuration.itemsPerRegion else { break }
                if let mid = item.video.ownerMID, mid > 0,
                    ownerCounts[mid, default: 0] >= configuration.maxSectionPerOwner
                {
                    continue
                }
                chosen.append(item)
                sectionUsedBVIDs.insert(item.video.bvid)
                if let mid = item.video.ownerMID, mid > 0 {
                    ownerCounts[mid, default: 0] += 1
                }
            }
            guard chosen.count >= 2 else { continue }
            let effectiveAffinity = max(0, (profile.regionWeights[regionID] ?? 0) - (negativeFeedback.penalizedRegionWeights[regionID] ?? 0))
            sections.append(
                DailyPicksSection(
                    regionID: regionID,
                    title: region.title,
                    systemImage: region.systemImage,
                    affinityScore: effectiveAffinity,
                    items: chosen))
        }

        let newlyDisplayed = todayPicks.map(\.video.bvid) + sections.flatMap { $0.items.map(\.video.bvid) }
        var shownOrdered = Array(excludedBVIDs)
        var shownSet = excludedBVIDs
        for bvid in newlyDisplayed where shownSet.insert(bvid).inserted {
            shownOrdered.append(bvid)
        }

        let remainingFreshCount = eligible.count - newlyDisplayed.count
        let nextBatchIndex = newlyDisplayed.isEmpty ? previousBatchIndex : (previousBatchIndex + 1)

        return DailyPicksSnapshot(
            dayKey: dayKey,
            generatedAt: now,
            batchIndex: max(1, nextBatchIndex),
            isSignedIn: isSignedIn,
            accountMID: accountMID,
            profileSummary: profile.summary,
            todayPicks: todayPicks,
            regionSections: sections,
            degradedSources: degradedSources,
            shownBVIDsToday: shownOrdered,
            hasRemainingCandidates: remainingFreshCount >= 3)
    }

    private static func scoreCandidate(
        _ candidate: DailyPicksCandidate,
        profile: DailyPicksInterestProfile,
        negativeFeedback: DailyPicksNegativeFeedback,
        now: Date
    ) -> DailyPicksScoredVideo {
        let region = DailyPicksRegion.resolve(tid: candidate.tid, tname: candidate.tname)
        let regionAffinity = region.id > 0 ? (profile.regionWeights[region.id] ?? 0) : 0
        let ownerMID = candidate.video.ownerMID ?? 0
        let ownerAffinity = ownerMID > 0 ? (profile.ownerWeights[ownerMID] ?? 0) : 0
        let isFollowedOwner = ownerMID > 0 && profile.followedOwnerMIDs.contains(ownerMID)

        let titleTokens = DailyPicksProfileBuilder.extractKeywords(from: candidate.video.title)
        let keywordAffinity: Double
        if !titleTokens.isEmpty, !profile.keywordWeights.isEmpty {
            let matched = titleTokens.compactMap { profile.keywordWeights[$0] }
            keywordAffinity = matched.isEmpty ? 0 : min(1.0, matched.reduce(0, +) / 1.8)
        } else {
            keywordAffinity = 0
        }

        let hasPersonalSignals = profile.summary.totalSignalCount > 0
        let interestComponent: Double
        if hasPersonalSignals {
            let blended = min(
                1.0,
                regionAffinity * 0.50 + ownerAffinity * 0.35 + keywordAffinity * 0.25 + (isFollowedOwner ? 0.15 : 0))
            interestComponent = blended * 40.0
        } else {
            interestComponent = 16.0
        }

        // Engagement quality (Bayesian smoothed ratios against view count)
        let views = Double(max(candidate.video.view ?? 0, 0))
        let smoothedViews = views + 2500.0
        let favRate = Double(max(candidate.video.favorite ?? 0, 0)) / smoothedViews
        let coinRate = Double(max(candidate.video.coin ?? 0, 0)) / smoothedViews
        let likeRate = Double(max(candidate.video.like ?? 0, 0)) / smoothedViews
        let replyRate = Double(max(candidate.video.reply ?? 0, 0)) / smoothedViews

        let normalizedEngagement = min(
            1.0,
            min(favRate / 0.04, 1.0) * 0.38
                + min(coinRate / 0.03, 1.0) * 0.28
                + min(likeRate / 0.10, 1.0) * 0.24
                + min(replyRate / 0.008, 1.0) * 0.10)
        let popularityFloor = views > 0 ? min(1.0, log10(views + 10) / 6.5) * 0.20 : 0.0
        let qualityComponent = min(1.0, normalizedEngagement * 0.85 + popularityFloor) * 28.0

        // Authority & multi-source convergence
        var authorityRatio = 0.0
        if let rank = candidate.rankPosition, rank > 0 {
            authorityRatio = max(authorityRatio, max(0.35, 1.0 - Double(rank - 1) / 80.0))
        }
        if candidate.sources.contains(.weekly) {
            authorityRatio = max(authorityRatio, 0.88)
        }
        if candidate.sources.contains(.popular) {
            authorityRatio = max(authorityRatio, 0.62)
        }
        if candidate.sources.contains(.recommend) {
            authorityRatio = max(authorityRatio, 0.55)
        }
        if candidate.sources.contains(.related) {
            authorityRatio = max(authorityRatio, 0.50)
        }
        let multiSourceBonus = min(0.25, Double(max(0, candidate.sources.count - 1)) * 0.12)
        let authorityComponent = min(1.0, authorityRatio + multiSourceBonus) * 18.0

        // Freshness
        let freshnessRatio: Double
        if let pubdate = candidate.video.pubdate, pubdate > 0 {
            let ageDays = max(0, now.timeIntervalSince1970 - Double(pubdate)) / 86_400.0
            if ageDays <= 3 {
                freshnessRatio = 1.0
            } else if ageDays <= 14 {
                freshnessRatio = 0.88
            } else if ageDays <= 45 {
                freshnessRatio = 0.68
            } else {
                freshnessRatio = max(0.30, 0.68 * pow(0.5, (ageDays - 45) / 90.0))
            }
        } else {
            freshnessRatio = 0.60
        }
        let freshnessComponent = freshnessRatio * 14.0

        // Duration fit penalty / slight bonus
        var durationAdjustment = 0.0
        if let duration = candidate.video.duration, duration > 0 {
            if duration < 25, (profile.preferredDurationSeconds ?? 300) >= 120 {
                durationAdjustment = -6.0
            } else if let preferred = profile.preferredDurationSeconds, preferred > 0 {
                let ratio = Double(duration) / Double(preferred)
                if ratio >= 0.45 && ratio <= 2.4 {
                    durationAdjustment = 2.5
                }
            }
        }

        // Local negative feedback penalties (demote penalized regions, UPs, and disliked topics).
        var negativePenalty = 0.0
        if region.id > 0, let regionPenalty = negativeFeedback.penalizedRegionWeights[region.id], regionPenalty > 0 {
            negativePenalty += regionPenalty * 18.0
        }
        if ownerMID > 0, let ownerPenalty = negativeFeedback.penalizedOwnerWeights[ownerMID], ownerPenalty > 0 {
            negativePenalty += ownerPenalty * 12.0
        }
        if !titleTokens.isEmpty, !negativeFeedback.penalizedKeywordWeights.isEmpty {
            let matchedPenalty = titleTokens.compactMap { negativeFeedback.penalizedKeywordWeights[$0] }.reduce(0, +)
            negativePenalty += min(1.5, matchedPenalty) * 10.0
        }

        let finalScore = max(
            0,
            min(
                100,
                interestComponent + qualityComponent + authorityComponent + freshnessComponent + durationAdjustment
                    - negativePenalty))

        let reason = resolveReason(
            candidate: candidate,
            region: region,
            regionAffinity: regionAffinity,
            ownerAffinity: ownerAffinity,
            isFollowedOwner: isFollowedOwner,
            favRate: favRate,
            coinRate: coinRate)

        return DailyPicksScoredVideo(
            video: candidate.video,
            primaryRegionID: region.id,
            primaryRegionTitle: region.title,
            score: (finalScore * 10).rounded() / 10,
            reasonText: reason,
            sourceLabels: candidate.sources.map(\.shortLabel))
    }

    private static func resolveReason(
        candidate: DailyPicksCandidate,
        region: DailyPicksRegion,
        regionAffinity: Double,
        ownerAffinity: Double,
        isFollowedOwner: Bool,
        favRate: Double,
        coinRate: Double
    ) -> String {
        if isFollowedOwner {
            return "关注的 UP"
        }
        if ownerAffinity >= 0.45 {
            return "常看 UP"
        }
        if candidate.sources.contains(.weekly) {
            return "每周必看"
        }
        if let rank = candidate.rankPosition, rank > 0, rank <= 15 {
            if candidate.sources.contains(.ranking(regionID: 0)) {
                return "全站榜 #\(rank)"
            }
            if region.id > 0 {
                return "\(region.title)榜 #\(rank)"
            }
        }
        if region.id > 0, regionAffinity >= 0.55 {
            return "常看\(region.title)"
        }
        if favRate >= 0.025 || coinRate >= 0.02 {
            return "高收藏口碑"
        }
        if candidate.sources.contains(.related) {
            return "与近期观看相关"
        }
        if candidate.sources.contains(.popular) {
            return "近期热门"
        }
        return region.id > 0 ? "\(region.title)精选" : "今日精选"
    }
}
