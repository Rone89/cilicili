import Foundation

nonisolated struct DailyPicksScoringConfiguration: Equatable, Sendable {
    static let defaultItemsPerRegion = 3
    static let validItemsPerRegionRange = 2...5

    let todayPickCount: Int
    let growthPickCount: Int
    let maxRegionSections: Int
    let itemsPerRegion: Int
    let maxTodayPerRegion: Int
    let maxTodayPerOwner: Int
    let maxSectionPerOwner: Int
    let recommendationStyle: DailyPicksRecommendationStyle
    let durationFilter: DailyPicksDurationFilter

    init(
        todayPickCount: Int = 6,
        growthPickCount: Int = 6,
        maxRegionSections: Int = 5,
        itemsPerRegion: Int = Self.defaultItemsPerRegion,
        maxTodayPerRegion: Int = 2,
        maxTodayPerOwner: Int = 1,
        maxSectionPerOwner: Int = 1,
        recommendationStyle: DailyPicksRecommendationStyle = .balanced,
        durationFilter: DailyPicksDurationFilter = .all
    ) {
        self.todayPickCount = max(1, todayPickCount)
        self.growthPickCount = max(0, growthPickCount)
        self.maxRegionSections = max(1, maxRegionSections)
        self.itemsPerRegion = Self.clampedItemsPerRegion(itemsPerRegion)
        self.maxTodayPerRegion = max(1, maxTodayPerRegion)
        self.maxTodayPerOwner = max(1, maxTodayPerOwner)
        self.maxSectionPerOwner = max(1, maxSectionPerOwner)
        self.recommendationStyle = recommendationStyle
        self.durationFilter = durationFilter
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
    /// Dominant primary region ID per UP mid inferred from watched/saved history (used when dynamic uploads omit `tid`).
    let ownerPrimaryRegionIDs: [Int: Int]
    /// Explicitly followed UP mids.
    let followedOwnerMIDs: Set<Int>
    /// Normalized 0...1 affinity per real Bilibili tag (lowercased ASCII / exact CJK key).
    let realTagWeights: [String: Double]
    /// Canonical display name for each real tag key.
    let realTagDisplayNames: [String: String]
    /// Normalized 0...1 affinity per extracted keyword token (title + tags).
    let keywordWeights: [String: Double]
    /// Videos already watched/seen by the user (excluded from recommendations).
    let watchedBVIDs: Set<String>
    /// Median preferred video duration (seconds) derived from engaged history/favorites.
    let preferredDurationSeconds: Int?
    /// Summary & detailed visualization insights surfaced in the Daily Picks header and Profile sheet.
    let summary: DailyPicksProfileSummary

    static let empty = DailyPicksInterestProfile(
        regionWeights: [:], ownerWeights: [:], ownerPrimaryRegionIDs: [:], followedOwnerMIDs: [], realTagWeights: [:],
        realTagDisplayNames: [:], keywordWeights: [:], watchedBVIDs: [], preferredDurationSeconds: nil,
        summary: DailyPicksProfileSummary(
            historySampleCount: 0, favoriteCount: 0, watchLaterCount: 0, followingCount: 0, topRegionTitles: [],
            preferredDurationSeconds: nil, insights: .empty))

    /// Top primary region IDs suitable for fetching regional charts, prioritizing user-pinned regions first
    /// and falling back to cold-start regions.
    func topRankingRegionIDs(limit: Int = 4, pinnedRegionIDs: [Int] = []) -> [Int] {
        var result: [Int] = []
        for pinnedID in pinnedRegionIDs
        where result.count < limit && DailyPicksRegion.primary(for: pinnedID)?.supportsRankingChart == true
            && !result.contains(pinnedID)
        {
            result.append(pinnedID)
        }
        let ranked = regionWeights
            .filter { $0.key > 0 && DailyPicksRegion.primary(for: $0.key)?.supportsRankingChart == true }
            .sorted { lhs, rhs in
                if abs(lhs.value - rhs.value) > 0.0001 { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .map(\.key)
        for id in ranked where result.count < limit && !result.contains(id) {
            result.append(id)
        }
        for fallback in DailyPicksRegion.coldStartRankingRegionIDs where result.count < limit && !result.contains(fallback) {
            result.append(fallback)
        }
        return result
    }
}

nonisolated enum DailyPicksGrowthCalculator {
    static let minimumMeasuredIntervalSeconds: TimeInterval = 12 * 3600
    static let maximumMeasuredIntervalSeconds: TimeInterval = 7 * 86_400
    static let maximumEstimatedAgeDays: Double = 30.0

    static func compute(
        for candidate: DailyPicksCandidate,
        samples: [DailyPicksStatSample]?,
        now: Date = Date()
    ) -> DailyPicksGrowthMetric? {
        let currentView = max(candidate.video.view ?? 0, 0)
        let currentFav = max(candidate.video.favorite ?? 0, 0)
        let currentReply = max(candidate.video.reply ?? 0, 0)
        guard currentView > 0 else { return nil }

        // 1. Try real 24h measured delta from retained local snapshot (>= 12h old, <= 7d old).
        if let samples, !samples.isEmpty {
            let eligibleBaselines = samples.filter { sample in
                let elapsed = now.timeIntervalSince(sample.capturedAt)
                return elapsed >= minimumMeasuredIntervalSeconds && elapsed <= maximumMeasuredIntervalSeconds
            }
            // Prefer the baseline closest to 24 hours ago.
            if let baseline = eligibleBaselines.min(by: { lhs, rhs in
                abs(now.timeIntervalSince(lhs.capturedAt) - 86_400)
                    < abs(now.timeIntervalSince(rhs.capturedAt) - 86_400)
            }) {
                let elapsed = max(now.timeIntervalSince(baseline.capturedAt), minimumMeasuredIntervalSeconds)
                let scale = 86_400.0 / elapsed
                let viewDelta24h = Double(max(0, currentView - baseline.view)) * scale
                let favDelta24h = Double(max(0, currentFav - baseline.favorite)) * scale
                let replyDelta24h = Double(max(0, currentReply - baseline.reply)) * scale
                if viewDelta24h >= 500 || favDelta24h >= 20 {
                    let score = velocityScore(
                        viewPer24h: viewDelta24h, favPer24h: favDelta24h, replyPer24h: replyDelta24h, isEstimated: false)
                    let badge = formattedBadge(viewPer24h: viewDelta24h, favPer24h: favDelta24h, isEstimated: false)
                    return DailyPicksGrowthMetric(
                        viewDeltaPer24h: viewDelta24h,
                        favoriteDeltaPer24h: favDelta24h,
                        replyDeltaPer24h: replyDelta24h,
                        velocityScore: score,
                        isEstimated: false,
                        badgeText: badge)
                }
            }
        }

        // 2. Fallback to estimated daily velocity for recently uploaded videos (<= 30 days old).
        guard let pubdate = candidate.video.pubdate, pubdate > 0 else { return nil }
        let ageDays = max(0.25, now.timeIntervalSince1970 - Double(pubdate)) / 86_400.0
        guard ageDays <= maximumEstimatedAgeDays else { return nil }

        let viewPer24h = Double(currentView) / ageDays
        let favPer24h = Double(currentFav) / ageDays
        let replyPer24h = Double(currentReply) / ageDays
        guard viewPer24h >= 1_500 || favPer24h >= 40 else { return nil }

        let score = velocityScore(
            viewPer24h: viewPer24h, favPer24h: favPer24h, replyPer24h: replyPer24h, isEstimated: true)
        let badge = formattedBadge(viewPer24h: viewPer24h, favPer24h: favPer24h, isEstimated: true)
        return DailyPicksGrowthMetric(
            viewDeltaPer24h: viewPer24h,
            favoriteDeltaPer24h: favPer24h,
            replyDeltaPer24h: replyPer24h,
            velocityScore: score,
            isEstimated: true,
            badgeText: badge)
    }

    private static func velocityScore(
        viewPer24h: Double,
        favPer24h: Double,
        replyPer24h: Double,
        isEstimated: Bool
    ) -> Double {
        let viewPart = min(1.0, log10(max(viewPer24h, 1) + 1) / 6.0) * 48.0
        let favPart = min(1.0, log10(max(favPer24h, 1) + 1) / 4.5) * 32.0
        let replyPart = min(1.0, log10(max(replyPer24h, 1) + 1) / 3.5) * 12.0
        let measuredBonus = isEstimated ? 0.0 : 8.0
        return ((min(100.0, viewPart + favPart + replyPart + measuredBonus)) * 10).rounded() / 10
    }

    static func formattedBadge(viewPer24h: Double, favPer24h: Double, isEstimated: Bool) -> String {
        let prefix = isEstimated ? "日均" : "24h"
        let suffix = isEstimated ? " · 估算" : ""
        if favPer24h >= 500, favPer24h / max(viewPer24h, 1) >= 0.045 {
            return "\(prefix) +\(compactNumber(favPer24h))收藏\(suffix)"
        }
        return "\(prefix) +\(compactNumber(viewPer24h))播放\(suffix)"
    }

    private static func compactNumber(_ value: Double) -> String {
        if value >= 10_000 {
            let wan = value / 10_000.0
            return wan >= 100 ? String(format: "%.0f万", wan) : String(format: "%.1f万", wan)
        }
        if value >= 1_000 {
            return String(format: "%.1fk", value / 1_000.0)
        }
        return "\(Int(value.rounded()))"
    }
}

nonisolated enum DailyPicksProfileBuilder {
    private static let historyHalfLifeDays: Double = 14.0
    private static let stopWords: Set<String> = [
        "的", "了", "是", "在", "我", "有", "和", "就", "不", "人", "都", "一", "一个", "上", "也", "很", "到",
        "说", "要", "去", "你", "会", "着", "没有", "看", "好", "自己", "这", "怎么", "什么", "为什么", "真的",
        "视频", "合集", "完整版", "官方", "最新", "第", "集", "期", "篇", "全", "超", "大", "小", "新",
    ]

    static func normalizedTagKey(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.allSatisfy(\.isASCII) ? trimmed.lowercased() : trimmed
    }

    static func build(
        from signals: [DailyPicksSignalEntry],
        extraWatchedBVIDs: Set<String> = [],
        lookbackDays: Double = 90.0,
        calendar: Calendar = .current,
        now: Date = Date()
    ) -> DailyPicksInterestProfile {
        let lookbackSeconds = max(1.0, lookbackDays) * 86_400.0
        var rawRegionScores: [Int: Double] = [:]
        var regionSampleCounts: [Int: Int] = [:]
        var rawOwnerScores: [Int: Double] = [:]
        var ownerRegionTallies: [Int: [Int: Double]] = [:]
        var ownerSampleCounts: [Int: Int] = [:]
        var ownerNames: [Int: String] = [:]
        var rawRealTagScores: [String: Double] = [:]
        var realTagDisplayNames: [String: String] = [:]
        var rawKeywordScores: [String: Double] = [:]
        var followedOwnerMIDs: Set<Int> = []
        var watchedBVIDs = extraWatchedBVIDs
        var engagedDurations: [Int] = []
        var completionRates: [Double] = []
        var hourlyHistogram = Array(repeating: 0, count: 24)
        var realTagSampledCount = 0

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
                guard ageSeconds <= lookbackSeconds else { continue }
                historyCount += 1
                let recencyDecay = pow(0.5, ageDays / historyHalfLifeDays)
                let recentWeekBoost = ageDays <= 7.0 ? 1.35 : 1.0
                let completionFactor = completionWeight(for: signal.completionRatio)
                weight = 1.0 * recencyDecay * recentWeekBoost * completionFactor
                if let ratio = signal.completionRatio {
                    completionRates.append(min(max(ratio, 0), 1))
                }
                let hour = calendar.component(.hour, from: signal.timestamp)
                if (0..<24).contains(hour) {
                    hourlyHistogram[hour] += 1
                }
                if let duration = signal.duration, duration >= 30, duration <= 7200,
                    (signal.completionRatio ?? 0.5) >= 0.35
                {
                    engagedDurations.append(duration)
                }
            case .favorite:
                guard lookbackDays >= 89 || ageSeconds <= lookbackSeconds else { continue }
                favoriteCount += 1
                let favDecay = pow(0.5, min(ageDays, 180) / 45.0)
                weight = 1.45 * max(favDecay, 0.35)
                if let duration = signal.duration, duration >= 30, duration <= 7200 {
                    engagedDurations.append(duration)
                }
            case .watchLater:
                guard lookbackDays >= 89 || ageSeconds <= lookbackSeconds else { continue }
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
                regionSampleCounts[region.id, default: 0] += 1
            }
            if let mid = signal.ownerMID, mid > 0 {
                rawOwnerScores[mid, default: 0] += weight * (signal.kind == .following ? 1.2 : 1.0)
                if region.id > 0 {
                    ownerRegionTallies[mid, default: [:]][region.id, default: 0] += weight
                }
                if signal.kind != .following {
                    ownerSampleCounts[mid, default: 0] += 1
                }
                if let name = signal.ownerName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                    ownerNames[mid] = name
                }
            }
            if !signal.tags.isEmpty {
                realTagSampledCount += 1
                for rawTag in signal.tags {
                    let trimmed = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard trimmed.count >= 2, trimmed.count <= 14, !stopWords.contains(trimmed) else { continue }
                    let key = normalizedTagKey(trimmed)
                    rawRealTagScores[key, default: 0] += weight * 1.05
                    if realTagDisplayNames[key] == nil {
                        realTagDisplayNames[key] = trimmed
                    }
                    rawKeywordScores[key, default: 0] += weight * 0.90
                }
            }
            if signal.kind != .following {
                for token in extractKeywords(from: signal.title) {
                    rawKeywordScores[token, default: 0] += weight * 0.45
                }
            }
        }

        let normalizedRegions = normalize(rawRegionScores)
        let normalizedOwners = normalize(rawOwnerScores)
        let normalizedRealTags = normalize(topEntries(rawRealTagScores, limit: 60))
        let normalizedKeywords = normalize(topEntries(rawKeywordScores, limit: 100))

        let preferredDuration: Int?
        if engagedDurations.count >= 3 {
            let sorted = engagedDurations.sorted()
            preferredDuration = sorted[sorted.count / 2]
        } else {
            preferredDuration = nil
        }

        let averageCompletion: Double? =
            completionRates.isEmpty ? nil : (completionRates.reduce(0, +) / Double(completionRates.count))

        let totalRegionRaw = rawRegionScores.values.reduce(0, +)
        let regionBreakdown: [DailyPicksRegionStat] = rawRegionScores
            .sorted { lhs, rhs in
                if abs(lhs.value - rhs.value) > 0.0001 { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(8)
            .compactMap { regionID, score in
                guard let region = DailyPicksRegion.primary(for: regionID), totalRegionRaw > 0 else { return nil }
                return DailyPicksRegionStat(
                    regionID: regionID,
                    title: region.title,
                    systemImage: region.systemImage,
                    share: min(max(score / totalRegionRaw, 0), 1),
                    sampleCount: regionSampleCounts[regionID] ?? 1)
            }

        let topRegionTitles = regionBreakdown.prefix(3).map(\.title)

        // Merge real tags (priority) + extracted topic keywords into up to 20 displayable weighted tags.
        var combinedTags: [DailyPicksWeightedTag] = []
        var seenTagKeys = Set<String>()
        for (key, weight) in normalizedRealTags.sorted(by: { lhs, rhs in
            if abs(lhs.value - rhs.value) > 0.0001 { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }) {
            guard combinedTags.count < 16 else { break }
            if seenTagKeys.insert(key).inserted {
                combinedTags.append(
                    DailyPicksWeightedTag(
                        name: realTagDisplayNames[key] ?? key, weight: weight, isRealTag: true))
            }
        }
        for (key, weight) in normalizedKeywords.sorted(by: { lhs, rhs in
            if abs(lhs.value - rhs.value) > 0.0001 { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }) {
            guard combinedTags.count < 20 else { break }
            if seenTagKeys.insert(key).inserted {
                combinedTags.append(DailyPicksWeightedTag(name: key, weight: weight, isRealTag: false))
            }
        }

        let topOwners: [DailyPicksOwnerStat] = rawOwnerScores
            .filter { (ownerSampleCounts[$0.key] ?? 0) > 0 || followedOwnerMIDs.contains($0.key) }
            .sorted { lhs, rhs in
                if abs(lhs.value - rhs.value) > 0.0001 { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(10)
            .compactMap { mid, _ in
                guard let name = ownerNames[mid], !name.isEmpty else { return nil }
                return DailyPicksOwnerStat(
                    mid: mid,
                    name: name,
                    sampleCount: max(ownerSampleCounts[mid] ?? 0, followedOwnerMIDs.contains(mid) ? 1 : 0),
                    isFollowed: followedOwnerMIDs.contains(mid))
            }

        let peakHourRangeLabel = Self.peakHourLabel(from: hourlyHistogram)

        let insights = DailyPicksProfileInsights(
            topTags: combinedTags,
            regionBreakdown: regionBreakdown,
            topOwners: topOwners,
            hourlyDistribution: hourlyHistogram,
            peakHourRangeLabel: peakHourRangeLabel,
            averageCompletionRate: averageCompletion,
            realTagSampledCount: realTagSampledCount)

        let summary = DailyPicksProfileSummary(
            historySampleCount: historyCount,
            favoriteCount: favoriteCount,
            watchLaterCount: watchLaterCount,
            followingCount: followingCount,
            topRegionTitles: topRegionTitles,
            preferredDurationSeconds: preferredDuration,
            insights: insights)

        let ownerPrimaryRegionIDs: [Int: Int] = ownerRegionTallies.compactMapValues { counts in
            counts.max { lhs, rhs in
                if abs(lhs.value - rhs.value) > 0.0001 { return lhs.value < rhs.value }
                return lhs.key > rhs.key
            }?.key
        }

        return DailyPicksInterestProfile(
            regionWeights: normalizedRegions,
            ownerWeights: normalizedOwners,
            ownerPrimaryRegionIDs: ownerPrimaryRegionIDs,
            followedOwnerMIDs: followedOwnerMIDs,
            realTagWeights: normalizedRealTags,
            realTagDisplayNames: realTagDisplayNames,
            keywordWeights: normalizedKeywords,
            watchedBVIDs: watchedBVIDs,
            preferredDurationSeconds: preferredDuration,
            summary: summary)
    }

    static func peakHourLabel(from histogram: [Int]) -> String? {
        guard histogram.count == 24, histogram.reduce(0, +) >= 3 else { return nil }
        var bestStart = 0
        var bestSum = -1
        for start in 0..<24 {
            let sum = histogram[start] + histogram[(start + 1) % 24]
            if sum > bestSum {
                bestSum = sum
                bestStart = start
            }
        }
        guard bestSum > 0 else { return nil }
        let end = (bestStart + 2) % 24
        let period: String
        switch bestStart {
        case 0..<5: period = "深夜"
        case 5..<9: period = "清晨"
        case 9..<12: period = "上午"
        case 12..<14: period = "午间"
        case 14..<18: period = "下午"
        case 18..<22: period = "晚间"
        default: period = "夜间"
        }
        return String(format: "%@ %02d:00–%02d:00", period, bestStart, end)
    }

    static func extractKeywords(from title: String) -> [String] {
        var tokens: [String] = []
        var seen = Set<String>()

        let scalars = title.unicodeScalars
        var index = scalars.startIndex
        while index < scalars.endIndex {
            while index < scalars.endIndex, isKeywordDelimiter(scalars[index]) {
                scalars.formIndex(after: &index)
            }
            guard index < scalars.endIndex else { break }
            let tokenStart = index
            while index < scalars.endIndex, !isKeywordDelimiter(scalars[index]) {
                scalars.formIndex(after: &index)
            }
            let part = String(scalars[tokenStart..<index])
            guard part.count >= 2 else { continue }
            if part.allSatisfy(\.isASCII) {
                let lower = part.lowercased()
                if lower.count >= 2, lower.count <= 18, !lower.allSatisfy(\.isNumber),
                    seen.insert(lower).inserted
                {
                    tokens.append(lower)
                }
            } else {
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

    private static func isKeywordDelimiter(_ scalar: UnicodeScalar) -> Bool {
        if scalar.properties.isWhitespace { return true }
        switch scalar.value {
        case 0x0021, // !
             0x0028, // (
             0x0029, // )
             0x002C, // ,
             0x002D, // -
             0x002E, // .
             0x002F, // /
             0x003A, // :
             0x003B, // ;
             0x003C, // <
             0x003E, // >
             0x003F, // ?
             0x005B, // [
             0x005C, // \
             0x005D, // ]
             0x005F, // _
             0x007C, // |
             0x007E, // ~
             0x00B7, // ·
             0x2014, // —
             0x2022, // •
             0x3002, // 。
             0x300A, // 《
             0x300B, // 》
             0x300C, // 「
             0x300D, // 」
             0x300E, // 『
             0x300F, // 』
             0x3010, // 【
             0x3011, // 】
             0xFF01, // ！
             0xFF08, // （
             0xFF09, // ）
             0xFF0C, // ，
             0xFF1A, // ：
             0xFF1B, // ；
             0xFF1F: // ？
            return true
        default:
            return false
        }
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
        userPreferences: DailyPicksUserPreferences = .empty,
        statSnapshots: [String: [DailyPicksStatSample]] = [:],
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
            if !configuration.durationFilter.matches(durationSeconds: candidate.video.duration) { return false }
            if profile.watchedBVIDs.contains(bvid) { return false }
            if dislikedBVIDs.contains(bvid) { return false }
            if excludedBVIDs.contains(bvid) { return false }
            if let mid = candidate.video.ownerMID, mid > 0, blockedOwnerMIDs.contains(Int64(mid)) {
                return false
            }
            return true
        }

        let scored: [DailyPicksScoredVideo] = eligible
            .map { candidate in
                let growth = DailyPicksGrowthCalculator.compute(
                    for: candidate, samples: statSnapshots[candidate.bvid], now: now)
                return scoreCandidate(
                    candidate,
                    profile: profile,
                    negativeFeedback: negativeFeedback,
                    userPreferences: userPreferences,
                    style: configuration.recommendationStyle,
                    growthMetric: growth,
                    now: now)
            }
            .sorted { lhs, rhs in
                if abs(lhs.score - rhs.score) > 0.0001 { return lhs.score > rhs.score }
                return lhs.video.bvid < rhs.video.bvid
            }

        // 1. Select global 「今日必看」 with cross-region & per-owner diversity constraints,
        //    plus up to 2 serendipitous cross-region discovery picks when style == .discovery.
        var todayPicks: [DailyPicksScoredVideo] = []
        var usedBVIDs: Set<String> = []
        var todayRegionCounts: [Int: Int] = [:]
        var todayOwnerCounts: [Int: Int] = [:]

        let discoveryTargetCount: Int = {
            guard configuration.recommendationStyle == .discovery,
                profile.summary.totalSignalCount > 0,
                configuration.todayPickCount >= 3
            else { return 0 }
            return min(2, max(1, configuration.todayPickCount / 3))
        }()
        let coreTodayLimit = max(1, configuration.todayPickCount - discoveryTargetCount)

        for item in scored {
            guard todayPicks.count < coreTodayLimit else { break }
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
            usedBVIDs.insert(item.video.bvid)
            if item.primaryRegionID > 0 {
                todayRegionCounts[item.primaryRegionID, default: 0] += 1
            }
            if let mid = item.video.ownerMID, mid > 0 {
                todayOwnerCounts[mid, default: 0] += 1
            }
        }

        if discoveryTargetCount > 0, todayPicks.count < configuration.todayPickCount {
            let dominantRegions = Set(
                profile.regionWeights
                    .filter { $0.key > 0 }
                    .sorted { lhs, rhs in
                        if abs(lhs.value - rhs.value) > 0.0001 { return lhs.value > rhs.value }
                        return lhs.key < rhs.key
                    }
                    .prefix(2)
                    .map(\.key)
            )
            let discoveryCandidates = scored.filter { item in
                guard !usedBVIDs.contains(item.video.bvid), item.primaryRegionID > 0 else { return false }
                if dominantRegions.contains(item.primaryRegionID) { return false }
                if negativeFeedback.isRegionPenalized(item.primaryRegionID) { return false }
                if let mid = item.video.ownerMID, mid > 0,
                    todayOwnerCounts[mid, default: 0] >= configuration.maxTodayPerOwner
                {
                    return false
                }
                return true
            }.sorted { lhs, rhs in
                let lhsMerit =
                    (lhs.scoreBreakdown?.qualityScore ?? 0) + (lhs.scoreBreakdown?.growthScore ?? 0)
                    + (lhs.scoreBreakdown?.authorityScore ?? 0)
                let rhsMerit =
                    (rhs.scoreBreakdown?.qualityScore ?? 0) + (rhs.scoreBreakdown?.growthScore ?? 0)
                    + (rhs.scoreBreakdown?.authorityScore ?? 0)
                if abs(lhsMerit - rhsMerit) > 0.0001 { return lhsMerit > rhsMerit }
                return lhs.score > rhs.score
            }

            var discoveryAdded = 0
            for item in discoveryCandidates {
                guard discoveryAdded < discoveryTargetCount, todayPicks.count < configuration.todayPickCount else { break }
                if todayRegionCounts[item.primaryRegionID, default: 0] >= configuration.maxTodayPerRegion {
                    continue
                }
                if let mid = item.video.ownerMID, mid > 0,
                    todayOwnerCounts[mid, default: 0] >= configuration.maxTodayPerOwner
                {
                    continue
                }
                let tagged = item.withDiscoveryPick(
                    reasonText: "破圈发现 · \(item.primaryRegionTitle)",
                    highlight: "破圈探索：来自常看分区之外的高口碑/高增长优质内容")
                todayPicks.append(tagged)
                usedBVIDs.insert(tagged.video.bvid)
                todayRegionCounts[tagged.primaryRegionID, default: 0] += 1
                if let mid = tagged.video.ownerMID, mid > 0 {
                    todayOwnerCounts[mid, default: 0] += 1
                }
                discoveryAdded += 1
            }
        }

        if todayPicks.count < configuration.todayPickCount {
            for item in scored where !usedBVIDs.contains(item.video.bvid) {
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
                usedBVIDs.insert(item.video.bvid)
                if item.primaryRegionID > 0 {
                    todayRegionCounts[item.primaryRegionID, default: 0] += 1
                }
                if let mid = item.video.ownerMID, mid > 0 {
                    todayOwnerCounts[mid, default: 0] += 1
                }
            }
        }

        if todayPicks.count < configuration.todayPickCount {
            for item in scored where !usedBVIDs.contains(item.video.bvid) {
                guard todayPicks.count < configuration.todayPickCount else { break }
                todayPicks.append(item)
                usedBVIDs.insert(item.video.bvid)
            }
        }

        // 2. Select dedicated 「增长榜」 from remaining candidates with growth velocity metrics.
        var growthPicks: [DailyPicksScoredVideo] = []
        if configuration.growthPickCount > 0 {
            let growthPool = scored
                .filter { !usedBVIDs.contains($0.video.bvid) && $0.growthMetric != nil }
                .sorted { lhs, rhs in
                    let lMeasured = (lhs.growthMetric?.isEstimated == false) ? 1 : 0
                    let rMeasured = (rhs.growthMetric?.isEstimated == false) ? 1 : 0
                    if lMeasured != rMeasured { return lMeasured > rMeasured }
                    let lVel = (lhs.growthMetric?.velocityScore ?? 0) + lhs.score * 0.18
                    let rVel = (rhs.growthMetric?.velocityScore ?? 0) + rhs.score * 0.18
                    if abs(lVel - rVel) > 0.0001 { return lVel > rVel }
                    return lhs.video.bvid < rhs.video.bvid
                }

            var growthRegionCounts: [Int: Int] = [:]
            var growthOwnerCounts: [Int: Int] = [:]
            for item in growthPool {
                guard growthPicks.count < configuration.growthPickCount else { break }
                if item.primaryRegionID > 0, growthRegionCounts[item.primaryRegionID, default: 0] >= 2 {
                    continue
                }
                if let mid = item.video.ownerMID, mid > 0, growthOwnerCounts[mid, default: 0] >= 1 {
                    continue
                }
                let displayItem =
                    item.growthMetric.map { item.withReasonText($0.badgeText) } ?? item
                growthPicks.append(displayItem)
                usedBVIDs.insert(item.video.bvid)
                if item.primaryRegionID > 0 {
                    growthRegionCounts[item.primaryRegionID, default: 0] += 1
                }
                if let mid = item.video.ownerMID, mid > 0 {
                    growthOwnerCounts[mid, default: 0] += 1
                }
            }
        }
        let hasMeasuredGrowthSnapshots = growthPicks.contains(where: { $0.growthMetric?.isEstimated == false })

        // 3. Group remaining candidates into primary region sections ranked by pinned priority then user affinity.
        let remainingAfterBoards = scored.filter { !usedBVIDs.contains($0.video.bvid) && $0.primaryRegionID > 0 }
        let groupedByRegion = Dictionary(grouping: remainingAfterBoards, by: \.primaryRegionID)

        let pinnedOrderMap: [Int: Int] = Dictionary(
            uniqueKeysWithValues: userPreferences.pinnedRegionIDs.enumerated().map { ($1, $0) })

        let sortedRegionIDs = groupedByRegion.keys.sorted { lhs, rhs in
            let lhsPin = pinnedOrderMap[lhs]
            let rhsPin = pinnedOrderMap[rhs]
            if lhsPin != nil || rhsPin != nil {
                if let l = lhsPin, let r = rhsPin { return l < r }
                return lhsPin != nil
            }
            let lhsAffinity = (profile.regionWeights[lhs] ?? 0) - (negativeFeedback.penalizedRegionWeights[lhs] ?? 0)
            let rhsAffinity = (profile.regionWeights[rhs] ?? 0) - (negativeFeedback.penalizedRegionWeights[rhs] ?? 0)
            if abs(lhsAffinity - rhsAffinity) > 0.0001 { return lhsAffinity > rhsAffinity }
            let lhsTopScore = groupedByRegion[lhs]?.first?.score ?? 0
            let rhsTopScore = groupedByRegion[rhs]?.first?.score ?? 0
            if abs(lhsTopScore - rhsTopScore) > 0.0001 { return lhsTopScore > rhsTopScore }
            return lhs < rhs
        }

        var sections: [DailyPicksSection] = []
        let nonSuppressedRegionIDs = sortedRegionIDs.filter {
            pinnedOrderMap[$0] != nil || (negativeFeedback.penalizedRegionWeights[$0] ?? 0) < 1.25
        }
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
                if let mid = item.video.ownerMID, mid > 0 {
                    ownerCounts[mid, default: 0] += 1
                }
            }
            guard chosen.count >= 2 else { continue }
            let effectiveAffinity = max(
                0, (profile.regionWeights[regionID] ?? 0) - (negativeFeedback.penalizedRegionWeights[regionID] ?? 0))
            sections.append(
                DailyPicksSection(
                    regionID: regionID,
                    title: region.title,
                    systemImage: region.systemImage,
                    affinityScore: effectiveAffinity,
                    isPinned: pinnedOrderMap[regionID] != nil,
                    items: chosen))
        }

        let newlyDisplayed =
            todayPicks.map(\.video.bvid)
            + growthPicks.map(\.video.bvid)
            + sections.flatMap { $0.items.map(\.video.bvid) }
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
            growthPicks: growthPicks,
            hasMeasuredGrowthSnapshots: hasMeasuredGrowthSnapshots,
            regionSections: sections,
            degradedSources: degradedSources,
            shownBVIDsToday: shownOrdered,
            hasRemainingCandidates: remainingFreshCount >= 3)
    }

    /// Instant zero-network local multi-term search across the entire cached daily candidate pool,
    /// ranked by the user's active recommendation style and taste profile.
    static func searchPool(
        query: String,
        candidates: [DailyPicksCandidate],
        profile: DailyPicksInterestProfile,
        blockedOwnerMIDs: Set<Int64> = [],
        negativeFeedback: DailyPicksNegativeFeedback = .empty,
        userPreferences: DailyPicksUserPreferences = .empty,
        statSnapshots: [String: [DailyPicksStatSample]] = [:],
        configuration: DailyPicksScoringConfiguration = DailyPicksScoringConfiguration(),
        limit: Int = 24,
        now: Date = Date()
    ) -> [DailyPicksScoredVideo] {
        let terms = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !terms.isEmpty else { return [] }

        let deduped = deduplicate(candidates)
        let dislikedBVIDs = negativeFeedback.dislikedBVIDSet
        let matched = deduped.filter { candidate in
            guard !candidate.bvid.isEmpty, !candidate.video.isChargingExclusive else { return false }
            if dislikedBVIDs.contains(candidate.bvid) { return false }
            if let mid = candidate.video.ownerMID, mid > 0, blockedOwnerMIDs.contains(Int64(mid)) { return false }
            if !configuration.durationFilter.matches(durationSeconds: candidate.video.duration) { return false }

            let region = DailyPicksRegion.resolve(tid: candidate.tid, tname: candidate.tname)
            let haystack = [
                candidate.video.title,
                candidate.video.ownerName ?? "",
                candidate.tname ?? "",
                region.id > 0 ? region.title : "",
                candidate.tags.joined(separator: " "),
            ]
            .joined(separator: " ")
            .lowercased()
            return terms.allSatisfy { haystack.contains($0) }
        }

        return Array(
            matched.map { candidate in
                let growth = DailyPicksGrowthCalculator.compute(
                    for: candidate, samples: statSnapshots[candidate.bvid], now: now)
                return scoreCandidate(
                    candidate,
                    profile: profile,
                    negativeFeedback: negativeFeedback,
                    userPreferences: userPreferences,
                    style: configuration.recommendationStyle,
                    growthMetric: growth,
                    now: now)
            }
            .sorted { lhs, rhs in
                if abs(lhs.score - rhs.score) > 0.0001 { return lhs.score > rhs.score }
                return lhs.video.bvid < rhs.video.bvid
            }
            .prefix(max(1, limit)))
    }

    private static func styleBudgets(
        for style: DailyPicksRecommendationStyle
    ) -> (interest: Double, quality: Double, growth: Double, authority: Double, freshness: Double) {
        switch style {
        case .focused: (46.0, 21.0, 12.0, 13.0, 8.0)
        case .balanced: (38.0, 24.0, 14.0, 14.0, 10.0)
        case .discovery: (24.0, 28.0, 20.0, 16.0, 12.0)
        }
    }

    private static func scoreCandidate(
        _ candidate: DailyPicksCandidate,
        profile: DailyPicksInterestProfile,
        negativeFeedback: DailyPicksNegativeFeedback,
        userPreferences: DailyPicksUserPreferences,
        style: DailyPicksRecommendationStyle,
        growthMetric: DailyPicksGrowthMetric?,
        now: Date
    ) -> DailyPicksScoredVideo {
        let budgets = styleBudgets(for: style)
        let ownerMID = candidate.video.ownerMID ?? 0
        let resolvedRegion = DailyPicksRegion.resolve(tid: candidate.tid, tname: candidate.tname)
        let region: DailyPicksRegion = {
            if resolvedRegion.id > 0 { return resolvedRegion }
            if ownerMID > 0, let inferredID = profile.ownerPrimaryRegionIDs[ownerMID],
                let inferred = DailyPicksRegion.primary(for: inferredID)
            {
                return inferred
            }
            return resolvedRegion
        }()
        let isPinnedRegion = region.id > 0 && userPreferences.isRegionPinned(region.id)
        let regionAffinity = region.id > 0 ? (profile.regionWeights[region.id] ?? 0) : 0
        let ownerAffinity = ownerMID > 0 ? (profile.ownerWeights[ownerMID] ?? 0) : 0
        let isFollowedOwner =
            (ownerMID > 0 && profile.followedOwnerMIDs.contains(ownerMID))
            || candidate.sources.contains(.followingFeed)

        let titleTokens = DailyPicksProfileBuilder.extractKeywords(from: candidate.video.title)
        let candidateTagKeys = candidate.tags.map(DailyPicksProfileBuilder.normalizedTagKey)
        let allSemanticTokens = Array(Set(titleTokens + candidateTagKeys))

        // Real Bilibili tag match against candidate tags, title, or tname.
        var bestMatchedRealTag: (name: String, weight: Double)?
        var realTagAffinity = 0.0
        if !profile.realTagWeights.isEmpty {
            let lowerTitle = candidate.video.title.lowercased()
            let lowerTName = (candidate.tname ?? "").lowercased()
            var matchedWeights: [Double] = []
            for (tagKey, tagWeight) in profile.realTagWeights {
                let hitTag = candidateTagKeys.contains(tagKey)
                let hitText = lowerTitle.contains(tagKey.lowercased()) || lowerTName.contains(tagKey.lowercased())
                guard hitTag || hitText else { continue }
                let effective = tagWeight * (hitTag ? 1.0 : 0.78)
                matchedWeights.append(effective)
                if bestMatchedRealTag == nil || effective > (bestMatchedRealTag?.weight ?? 0) {
                    bestMatchedRealTag = (profile.realTagDisplayNames[tagKey] ?? tagKey, effective)
                }
            }
            if !matchedWeights.isEmpty {
                realTagAffinity = min(1.0, matchedWeights.sorted(by: >).prefix(3).reduce(0, +) / 1.5)
            }
        }

        let keywordAffinity: Double
        if !allSemanticTokens.isEmpty, !profile.keywordWeights.isEmpty {
            let matched = allSemanticTokens.compactMap { profile.keywordWeights[$0] }
            keywordAffinity = matched.isEmpty ? 0 : min(1.0, matched.reduce(0, +) / 1.8)
        } else {
            keywordAffinity = 0
        }

        let hasPersonalSignals = profile.summary.totalSignalCount > 0
        let interestComponent: Double
        if hasPersonalSignals {
            let blended = min(
                1.0,
                regionAffinity * 0.42 + ownerAffinity * 0.30 + max(realTagAffinity, keywordAffinity * 0.75) * 0.34
                    + (isFollowedOwner ? 0.14 : 0))
            interestComponent = blended * budgets.interest
        } else {
            interestComponent = budgets.interest * (15.0 / 38.0)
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
        let qualityComponent = min(1.0, normalizedEngagement * 0.85 + popularityFloor) * budgets.quality

        // Growth momentum component (measured 24h velocity or estimated daily velocity)
        let growthComponent = ((growthMetric?.velocityScore ?? 0) / 100.0) * budgets.growth

        // Authority & multi-source convergence
        var authorityRatio = 0.0
        if let rank = candidate.rankPosition, rank > 0 {
            authorityRatio = max(authorityRatio, max(0.35, 1.0 - Double(rank - 1) / 80.0))
        }
        if candidate.sources.contains(.weekly) {
            authorityRatio = max(authorityRatio, 0.88)
        }
        if candidate.sources.contains(.followingFeed) {
            authorityRatio = max(authorityRatio, 0.72)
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
        let authorityComponent = min(1.0, authorityRatio + multiSourceBonus) * budgets.authority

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
        let freshnessComponent = freshnessRatio * budgets.freshness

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

        // Active positive boost for user-pinned regions and custom boosted topic keywords
        let pinBoost = isPinnedRegion ? 7.0 : 0.0
        var matchedBoostedKeyword: String?
        if !userPreferences.boostedKeywords.isEmpty {
            let lowerTitle = candidate.video.title.lowercased()
            let lowerTName = (candidate.tname ?? "").lowercased()
            let lowerTags = candidate.tags.map { $0.lowercased() }
            for keyword in userPreferences.boostedKeywords {
                let lowerKW = keyword.lowercased()
                if lowerTitle.contains(lowerKW)
                    || lowerTName.contains(lowerKW)
                    || lowerTags.contains(where: { $0.contains(lowerKW) })
                {
                    matchedBoostedKeyword = keyword
                    break
                }
            }
        }
        let keywordBoost = matchedBoostedKeyword != nil ? 10.0 : 0.0

        // Local negative feedback penalties (demote penalized regions, UPs, and disliked topics/tags).
        var negativePenalty = 0.0
        if region.id > 0, !isPinnedRegion,
            let regionPenalty = negativeFeedback.penalizedRegionWeights[region.id], regionPenalty > 0
        {
            negativePenalty += regionPenalty * 18.0
        }
        if ownerMID > 0, let ownerPenalty = negativeFeedback.penalizedOwnerWeights[ownerMID], ownerPenalty > 0 {
            negativePenalty += ownerPenalty * 12.0
        }
        if !negativeFeedback.penalizedKeywordWeights.isEmpty {
            let lowerTitle = candidate.video.title.lowercased()
            var matchedPenalty = 0.0
            for (keyword, penaltyWeight) in negativeFeedback.penalizedKeywordWeights {
                if userPreferences.isKeywordBoosted(keyword) { continue }
                if allSemanticTokens.contains(keyword) || lowerTitle.contains(keyword.lowercased()) {
                    matchedPenalty += penaltyWeight
                }
            }
            negativePenalty += min(1.8, matchedPenalty) * 12.0
        }

        let adjustmentTotal = durationAdjustment + pinBoost + keywordBoost - negativePenalty
        let finalScore = max(
            0,
            min(
                100,
                interestComponent + qualityComponent + growthComponent + authorityComponent + freshnessComponent
                    + adjustmentTotal))

        let reason = resolveReason(
            candidate: candidate,
            region: region,
            regionAffinity: regionAffinity,
            ownerAffinity: ownerAffinity,
            isFollowedOwner: isFollowedOwner,
            isPinnedRegion: isPinnedRegion,
            matchedBoostedKeyword: matchedBoostedKeyword,
            matchedRealTag: bestMatchedRealTag,
            growthMetric: growthMetric,
            favRate: favRate,
            coinRate: coinRate)

        var explainHighlights: [String] = []
        if let matchedBoostedKeyword {
            explainHighlights.append("命中你的想看主题词「\(matchedBoostedKeyword)」（主动加权）")
        }
        if candidate.sources.contains(.followingFeed) {
            explainHighlights.append("来自你关注的 UP 主最新投稿")
        } else if isFollowedOwner {
            explainHighlights.append("已关注的 UP 主")
        } else if ownerAffinity >= 0.45 {
            explainHighlights.append("近期高频观看的 UP 主")
        }
        if isPinnedRegion {
            explainHighlights.append("已置顶关注「\(region.title)」分区（主动加权）")
        } else if region.id > 0, regionAffinity >= 0.45 {
            explainHighlights.append("匹配常看分区「\(region.title)」")
        }
        if let matchedTag = bestMatchedRealTag, matchedTag.weight >= 0.35 {
            explainHighlights.append("命中偏好标签「\(matchedTag.name)」")
        }
        if let growthMetric {
            explainHighlights.append(
                growthMetric.isEstimated
                    ? "近期发布增速亮眼（\(growthMetric.badgeText)）"
                    : "本机 24h 实测增长突出（\(growthMetric.badgeText)）")
        }
        if !candidate.sources.isEmpty {
            let joined = candidate.sources.map(\.shortLabel).joined(separator: " · ")
            if let rank = candidate.rankPosition, rank > 0 {
                explainHighlights.append("来源：\(joined)（最高 #\(rank)）")
            } else {
                explainHighlights.append("来源：\(joined)")
            }
        }
        if favRate >= 0.025 || coinRate >= 0.02 {
            explainHighlights.append("收藏/投币占比高于同播放均值")
        }
        if durationAdjustment > 0 {
            explainHighlights.append("视频时长贴合你的观看偏好")
        }
        if negativePenalty > 0.1 {
            explainHighlights.append("命中部分降权偏好，已按本机设置扣减分数")
        }

        let round1: (Double) -> Double = { ($0 * 10).rounded() / 10 }
        let breakdown = DailyPicksScoreBreakdown(
            interestScore: round1(interestComponent),
            interestMax: budgets.interest,
            qualityScore: round1(qualityComponent),
            qualityMax: budgets.quality,
            growthScore: round1(growthComponent),
            growthMax: budgets.growth,
            authorityScore: round1(authorityComponent),
            authorityMax: budgets.authority,
            freshnessScore: round1(freshnessComponent),
            freshnessMax: budgets.freshness,
            adjustmentScore: round1(adjustmentTotal),
            isDiscoveryPick: false,
            highlights: explainHighlights)

        return DailyPicksScoredVideo(
            video: candidate.video,
            primaryRegionID: region.id,
            primaryRegionTitle: region.title,
            score: round1(finalScore),
            reasonText: reason,
            sourceLabels: candidate.sources.map(\.shortLabel),
            growthMetric: growthMetric,
            scoreBreakdown: breakdown)
    }

    private static func resolveReason(
        candidate: DailyPicksCandidate,
        region: DailyPicksRegion,
        regionAffinity: Double,
        ownerAffinity: Double,
        isFollowedOwner: Bool,
        isPinnedRegion: Bool,
        matchedBoostedKeyword: String?,
        matchedRealTag: (name: String, weight: Double)?,
        growthMetric: DailyPicksGrowthMetric?,
        favRate: Double,
        coinRate: Double
    ) -> String {
        if let matchedBoostedKeyword {
            return "关注主题 · \(matchedBoostedKeyword)"
        }
        if candidate.sources.contains(.followingFeed) {
            return "关注新作"
        }
        if isFollowedOwner {
            return "关注的 UP"
        }
        if ownerAffinity >= 0.45 {
            return "常看 UP"
        }
        if let matchedRealTag, matchedRealTag.weight >= 0.45 {
            return "常看标签 · \(matchedRealTag.name)"
        }
        if isPinnedRegion, region.id > 0 {
            return "置顶分区 · \(region.title)"
        }
        if candidate.sources.contains(.weekly) {
            return "每周必看"
        }
        if let growthMetric, !growthMetric.isEstimated, growthMetric.velocityScore >= 68 {
            return growthMetric.badgeText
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
