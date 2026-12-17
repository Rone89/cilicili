import Foundation

/// Natural Monday-to-Sunday calendar week interval used for weekly viewing digests.
nonisolated struct DailyPicksWeekInterval: Equatable, Hashable, Codable, Sendable {
    let weekKey: String
    let startDate: Date
    /// Exclusive upper bound (next Monday 00:00 in local calendar).
    let endDate: Date
    let displayRange: String

    static func mondayFirstCalendar(from base: Calendar = .current) -> Calendar {
        var cal = base
        cal.firstWeekday = 2 // Monday
        cal.minimumDaysInFirstWeek = 4 // ISO 8601 week numbering
        return cal
    }

    static func currentWeek(for date: Date = Date(), calendar baseCalendar: Calendar = .current) -> DailyPicksWeekInterval {
        let cal = mondayFirstCalendar(from: baseCalendar)
        let startOfDay = cal.startOfDay(for: date)
        let weekday = cal.component(.weekday, from: startOfDay) // 1=Sun, 2=Mon, ..., 7=Sat
        let daysFromMonday = (weekday + 5) % 7
        let start = cal.date(byAdding: .day, value: -daysFromMonday, to: startOfDay) ?? startOfDay
        let end = cal.date(byAdding: .day, value: 7, to: start) ?? start.addingTimeInterval(7 * 86_400)
        return makeInterval(start: start, end: end, calendar: cal)
    }

    static func previousCompleteWeek(
        relativeTo date: Date = Date(),
        calendar baseCalendar: Calendar = .current
    ) -> DailyPicksWeekInterval {
        let cal = mondayFirstCalendar(from: baseCalendar)
        let current = currentWeek(for: date, calendar: cal)
        let prevStart = cal.date(byAdding: .day, value: -7, to: current.startDate)
            ?? current.startDate.addingTimeInterval(-7 * 86_400)
        return makeInterval(start: prevStart, end: current.startDate, calendar: cal)
    }

    /// Returns the last `count` completed natural weeks ordered from oldest to newest.
    static func recentCompleteWeeks(
        count: Int,
        relativeTo date: Date = Date(),
        calendar baseCalendar: Calendar = .current
    ) -> [DailyPicksWeekInterval] {
        guard count > 0 else { return [] }
        let cal = mondayFirstCalendar(from: baseCalendar)
        let current = currentWeek(for: date, calendar: cal)
        var intervals: [DailyPicksWeekInterval] = []
        for offset in stride(from: count, through: 1, by: -1) {
            let start = cal.date(byAdding: .day, value: -7 * offset, to: current.startDate)
                ?? current.startDate.addingTimeInterval(TimeInterval(-7 * offset * 86_400))
            let end = cal.date(byAdding: .day, value: 7, to: start) ?? start.addingTimeInterval(7 * 86_400)
            intervals.append(makeInterval(start: start, end: end, calendar: cal))
        }
        return intervals
    }

    func contains(_ timestamp: Date) -> Bool {
        timestamp >= startDate && timestamp < endDate
    }

    private static func makeInterval(start: Date, end: Date, calendar cal: Calendar) -> DailyPicksWeekInterval {
        let year = cal.component(.yearForWeekOfYear, from: start)
        let week = cal.component(.weekOfYear, from: start)
        let key = String(format: "%04d-W%02d", year, week)

        let inclusiveEnd = cal.date(byAdding: .day, value: -1, to: end) ?? end.addingTimeInterval(-1)
        let sMonth = cal.component(.month, from: start)
        let sDay = cal.component(.day, from: start)
        let eMonth = cal.component(.month, from: inclusiveEnd)
        let eDay = cal.component(.day, from: inclusiveEnd)
        let range = "\(sMonth)月\(sDay)日 – \(eMonth)月\(eDay)日"
        return DailyPicksWeekInterval(weekKey: key, startDate: start, endDate: end, displayRange: range)
    }
}

nonisolated struct DailyPicksWeeklyRegionDelta: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: Int { regionID }
    let regionID: Int
    let title: String
    let systemImage: String
    let share: Double
    /// Share change compared against the previous archived week (e.g. `+0.08` = +8 percentage points).
    let shareDelta: Double?
    let sampleCount: Int
}

nonisolated struct DailyPicksWeeklyTagDelta: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String { name }
    let name: String
    let weight: Double
    /// Weight change compared against the previous week (`nil` when no prior week exists or tag is brand new).
    let weightDelta: Double?
    let isNew: Bool
    let isRealTag: Bool
}

nonisolated struct DailyPicksWeeklyReport: Identifiable, Codable, Equatable, Sendable {
    var id: String { isInProgressPreview ? "preview-\(weekKey)" : weekKey }
    let weekKey: String
    let startDate: Date
    let endDate: Date
    let displayRange: String
    let generatedAt: Date
    let isInProgressPreview: Bool
    let accountMID: Int?

    let watchedVideoCount: Int
    let estimatedWatchMinutes: Int
    let averageCompletionRate: Double?
    let activeDaysCount: Int
    /// 7-element Monday (index 0) through Sunday (index 6) watch count array.
    let dailyCounts: [Int]
    let peakHourRangeLabel: String?

    let watchedCountDelta: Int?
    let completionRateDelta: Double?

    let topRegions: [DailyPicksWeeklyRegionDelta]
    let topTags: [DailyPicksWeeklyTagDelta]
    let topOwners: [DailyPicksOwnerStat]

    let summaryHeadline: String
    let highlights: [String]

    /// Generates a clean, privacy-safe plain-text Chinese digest suitable for system sharing or notes.
    func shareSummaryText() -> String {
        var lines: [String] = []
        let tag = isInProgressPreview ? "（本周预览）" : ""
        lines.append("📺 cilicili 观看周报 · \(weekKey)\(tag)")
        lines.append("周期：\(displayRange)")
        lines.append(summaryHeadline)

        let durationText =
            estimatedWatchMinutes >= 60
            ? String(format: "%.1f 小时", Double(estimatedWatchMinutes) / 60.0)
            : "\(estimatedWatchMinutes) 分钟"
        var metricsLine = "观看 \(watchedVideoCount) 条 · 估算时长 \(durationText) · 活跃 \(activeDaysCount)/7 天"
        if let averageCompletionRate {
            metricsLine += " · 完播率 \(Int((averageCompletionRate * 100).rounded()))%"
        }
        lines.append(metricsLine)

        if !topRegions.isEmpty {
            let regionsText = topRegions.prefix(4).map {
                "\($0.title) \(Int(($0.share * 100).rounded()))%"
            }.joined(separator: "、")
            lines.append("常看分区：\(regionsText)")
        }
        if !topTags.isEmpty {
            let tagsText = topTags.prefix(6).map { $0.isNew ? "\($0.name)(新)" : $0.name }.joined(separator: "、")
            lines.append("高频标签：\(tagsText)")
        }
        if !topOwners.isEmpty {
            let ownersText = topOwners.prefix(3).map(\.name).joined(separator: "、")
            lines.append("常看 UP：\(ownersText)")
        }
        if !highlights.isEmpty {
            lines.append("本周洞察：" + highlights.prefix(3).joined(separator: "；"))
        }
        return lines.joined(separator: "\n")
    }
}

nonisolated enum DailyPicksWeeklyReportBuilder {
    static let maxRetainedWeeks = 12
    static let defaultBackfillWeeks = 6

    static func buildReport(
        for interval: DailyPicksWeekInterval,
        signals: [DailyPicksSignalEntry],
        previousReport: DailyPicksWeeklyReport?,
        accountMID: Int?,
        isInProgressPreview: Bool,
        calendar baseCalendar: Calendar = .current,
        now: Date = Date()
    ) -> DailyPicksWeeklyReport? {
        let cal = DailyPicksWeekInterval.mondayFirstCalendar(from: baseCalendar)
        let weekHistory = signals.filter { $0.kind == .history && interval.contains($0.timestamp) }
        guard !weekHistory.isEmpty else { return nil }

        // Deduplicate multiple watches of the same BVID within the week while keeping richer metadata.
        var uniqueByKey: [String: DailyPicksSignalEntry] = [:]
        for item in weekHistory {
            let trimmedBVID = item.bvid?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let key = trimmedBVID.isEmpty ? "\(item.title)|\(Int(item.timestamp.timeIntervalSince1970))" : trimmedBVID
            if let existing = uniqueByKey[key] {
                if item.timestamp > existing.timestamp || item.tags.count > existing.tags.count {
                    uniqueByKey[key] = item.tags.isEmpty ? item.withTags(existing.tags) : item
                }
            } else {
                uniqueByKey[key] = item
            }
        }
        let dedupedHistory = Array(uniqueByKey.values)
        let followedMIDs = Set(signals.filter { $0.kind == .following }.compactMap(\.ownerMID))

        var dailyCounts = Array(repeating: 0, count: 7)
        var hourlyHistogram = Array(repeating: 0, count: 24)
        var completionValues: [Double] = []
        var estimatedSeconds: Double = 0

        for item in dedupedHistory {
            let dayOffset = cal.dateComponents([.day], from: interval.startDate, to: cal.startOfDay(for: item.timestamp)).day ?? 0
            if (0..<7).contains(dayOffset) {
                dailyCounts[dayOffset] += 1
            }
            let hour = cal.component(.hour, from: item.timestamp)
            if (0..<24).contains(hour) {
                hourlyHistogram[hour] += 1
            }
            if let ratio = item.completionRatio {
                completionValues.append(min(max(ratio, 0), 1))
            }
            if let duration = item.duration, duration > 0 {
                let effectiveRatio = min(max(item.completionRatio ?? 0.65, 0.1), 1.0)
                estimatedSeconds += Double(min(duration, 10_800)) * effectiveRatio
            }
        }

        let watchedCount = dedupedHistory.count
        let estimatedMinutes = max(1, Int((estimatedSeconds / 60.0).rounded()))
        let averageCompletion: Double? =
            completionValues.isEmpty ? nil : (completionValues.reduce(0, +) / Double(completionValues.count))
        let activeDaysCount = dailyCounts.filter { $0 > 0 }.count
        let peakHourRangeLabel = DailyPicksProfileBuilder.peakHourLabel(from: hourlyHistogram)

        // Reuse DailyPicksProfileBuilder on this week's scoped signals (with followings for badge awareness).
        let scopedSignals = dedupedHistory + signals.filter { $0.kind == .following }
        let weekProfile = DailyPicksProfileBuilder.build(
            from: scopedSignals,
            lookbackDays: 14,
            calendar: cal,
            now: min(now, interval.endDate))
        let insights = weekProfile.summary.insights ?? .empty

        let priorRegionMap: [Int: Double] = Dictionary(
            uniqueKeysWithValues: (previousReport?.topRegions ?? []).map { ($0.regionID, $0.share) })
        let topRegions: [DailyPicksWeeklyRegionDelta] = insights.regionBreakdown.prefix(6).map { stat in
            let delta: Double? = previousReport != nil ? (stat.share - (priorRegionMap[stat.regionID] ?? 0)) : nil
            return DailyPicksWeeklyRegionDelta(
                regionID: stat.regionID,
                title: stat.title,
                systemImage: stat.systemImage,
                share: stat.share,
                shareDelta: delta,
                sampleCount: stat.sampleCount)
        }

        let priorTagMap: [String: Double] = Dictionary(
            uniqueKeysWithValues: (previousReport?.topTags ?? []).map {
                (DailyPicksProfileBuilder.normalizedTagKey($0.name), $0.weight)
            })
        let topTags: [DailyPicksWeeklyTagDelta] = insights.topTags.prefix(12).map { tag in
            let key = DailyPicksProfileBuilder.normalizedTagKey(tag.name)
            let prevWeight = priorTagMap[key]
            let isNew = previousReport != nil && prevWeight == nil
            let delta: Double? = prevWeight.map { tag.weight - $0 }
            return DailyPicksWeeklyTagDelta(
                name: tag.name,
                weight: tag.weight,
                weightDelta: delta,
                isNew: isNew,
                isRealTag: tag.isRealTag)
        }

        let topOwners: [DailyPicksOwnerStat] = insights.topOwners
            .filter { $0.sampleCount > 0 }
            .prefix(5)
            .map { owner in
                DailyPicksOwnerStat(
                    mid: owner.mid,
                    name: owner.name,
                    sampleCount: owner.sampleCount,
                    isFollowed: owner.isFollowed || followedMIDs.contains(owner.mid))
            }

        let watchedCountDelta: Int? = previousReport.map { watchedCount - $0.watchedVideoCount }
        let completionRateDelta: Double? = {
            guard let curr = averageCompletion, let prev = previousReport?.averageCompletionRate else { return nil }
            return curr - prev
        }()

        let headline = buildHeadline(
            watchedCount: watchedCount, topRegions: topRegions, isInProgressPreview: isInProgressPreview)
        let highlights = buildHighlights(
            estimatedMinutes: estimatedMinutes,
            averageCompletion: averageCompletion,
            completionRateDelta: completionRateDelta,
            topRegions: topRegions,
            topTags: topTags,
            peakHourRangeLabel: peakHourRangeLabel)

        return DailyPicksWeeklyReport(
            weekKey: interval.weekKey,
            startDate: interval.startDate,
            endDate: interval.endDate,
            displayRange: interval.displayRange,
            generatedAt: now,
            isInProgressPreview: isInProgressPreview,
            accountMID: accountMID,
            watchedVideoCount: watchedCount,
            estimatedWatchMinutes: estimatedMinutes,
            averageCompletionRate: averageCompletion,
            activeDaysCount: activeDaysCount,
            dailyCounts: dailyCounts,
            peakHourRangeLabel: peakHourRangeLabel,
            watchedCountDelta: watchedCountDelta,
            completionRateDelta: completionRateDelta,
            topRegions: topRegions,
            topTags: topTags,
            topOwners: topOwners,
            summaryHeadline: headline,
            highlights: highlights)
    }

    /// Reconciles archived completed natural-week reports against retained 90-day history:
    /// automatically generates the previous complete week and backfills up to `backfillWeeks` missing weeks
    /// in chronological order so every week gets accurate week-over-week trend deltas, retaining up to `maxWeeks`.
    static func reconcileArchivedReports(
        existingReports: [DailyPicksWeeklyReport],
        signals: [DailyPicksSignalEntry],
        accountMID: Int?,
        maxWeeks: Int = maxRetainedWeeks,
        backfillWeeks: Int = defaultBackfillWeeks,
        calendar baseCalendar: Calendar = .current,
        now: Date = Date()
    ) -> [DailyPicksWeeklyReport] {
        let cal = DailyPicksWeekInterval.mondayFirstCalendar(from: baseCalendar)
        let matchingExisting = existingReports.filter { !$0.isInProgressPreview && $0.accountMID == accountMID }
        let otherAccountReports = existingReports.filter { !$0.isInProgressPreview && $0.accountMID != accountMID }

        var byWeekKey: [String: DailyPicksWeeklyReport] = Dictionary(
            uniqueKeysWithValues: matchingExisting.map { ($0.weekKey, $0) })

        let targetIntervals = DailyPicksWeekInterval.recentCompleteWeeks(
            count: max(1, min(backfillWeeks, maxWeeks)), relativeTo: now, calendar: cal)

        for interval in targetIntervals {
            let prevInterval = DailyPicksWeekInterval.previousCompleteWeek(
                relativeTo: interval.startDate.addingTimeInterval(3600), calendar: cal)
            let previousReport = byWeekKey[prevInterval.weekKey]

            if let existing = byWeekKey[interval.weekKey] {
                // Only refresh an already archived week if new history signals enrich it (e.g. more videos or real tags).
                if let candidate = buildReport(
                    for: interval, signals: signals, previousReport: previousReport, accountMID: accountMID,
                    isInProgressPreview: false, calendar: cal, now: now),
                    candidate.watchedVideoCount > existing.watchedVideoCount
                        || (existing.watchedCountDelta == nil && candidate.watchedCountDelta != nil)
                {
                    byWeekKey[interval.weekKey] = candidate
                }
            } else if let built = buildReport(
                for: interval, signals: signals, previousReport: previousReport, accountMID: accountMID,
                isInProgressPreview: false, calendar: cal, now: now)
            {
                byWeekKey[interval.weekKey] = built
            }
        }

        let sortedCurrentAccount = byWeekKey.values
            .sorted { $0.startDate > $1.startDate }
            .prefix(maxWeeks)

        return Array(sortedCurrentAccount) + otherAccountReports
    }

    private static func buildHeadline(
        watchedCount: Int,
        topRegions: [DailyPicksWeeklyRegionDelta],
        isInProgressPreview: Bool
    ) -> String {
        let prefix = isInProgressPreview ? "本周至今" : "上周"
        let regionNames = topRegions.prefix(2).map(\.title)
        if regionNames.count >= 2 {
            return "\(prefix)共观看 \(watchedCount) 条视频，最偏爱「\(regionNames[0])」与「\(regionNames[1])」"
        }
        if let first = regionNames.first {
            return "\(prefix)共观看 \(watchedCount) 条视频，重心集中在「\(first)」分区"
        }
        return "\(prefix)共观看 \(watchedCount) 条视频"
    }

    private static func buildHighlights(
        estimatedMinutes: Int,
        averageCompletion: Double?,
        completionRateDelta: Double?,
        topRegions: [DailyPicksWeeklyRegionDelta],
        topTags: [DailyPicksWeeklyTagDelta],
        peakHourRangeLabel: String?
    ) -> [String] {
        var items: [String] = []
        if let averageCompletion {
            let pct = Int((averageCompletion * 100).rounded())
            if let delta = completionRateDelta, abs(delta) >= 0.02 {
                let deltaPct = Int((delta * 100).rounded())
                let sign = deltaPct > 0 ? "+" : ""
                items.append("平均完播率 \(pct)%（较前一周 \(sign)\(deltaPct)%）")
            } else {
                items.append("平均完播率 \(pct)%")
            }
        }
        if let risingRegion = topRegions.max(by: { ($0.shareDelta ?? -1) < ($1.shareDelta ?? -1) }),
            let delta = risingRegion.shareDelta, delta >= 0.05
        {
            items.append("「\(risingRegion.title)」分区占比上升 \(Int((delta * 100).rounded()))%")
        }
        let newTags = topTags.filter(\.isNew).prefix(3).map(\.name)
        if !newTags.isEmpty {
            items.append("新晋兴趣标签：\(newTags.joined(separator: "、"))")
        }
        if let peakHourRangeLabel {
            items.append("活跃高峰时段：\(peakHourRangeLabel)")
        }
        if items.isEmpty {
            let hours = Double(estimatedMinutes) / 60.0
            let durationText = estimatedMinutes >= 60 ? String(format: "%.1f 小时", hours) : "\(estimatedMinutes) 分钟"
            items.append("估算累计观看时长约 \(durationText)")
        }
        return items
    }
}

/// Unencrypted local JSON archive for backing up and restoring Daily Picks preferences, snapshots, history, and weekly reports.
nonisolated struct DailyPicksBackupArchive: Codable, Equatable, Sendable {
    static let currentFormatVersion = 2

    let formatVersion: Int
    let exportedAt: Date
    let appVersion: String
    let negativeFeedback: DailyPicksNegativeFeedback
    let userPreferences: DailyPicksUserPreferences
    let statSnapshots: [String: [DailyPicksStatSample]]
    let videoTagCache: [String: [String]]
    let archivedHistorySignals: [DailyPicksSignalEntry]
    let weeklyReports: [DailyPicksWeeklyReport]
    let lastViewedWeeklyReportKey: String?

    init(
        formatVersion: Int = Self.currentFormatVersion,
        exportedAt: Date = Date(),
        appVersion: String,
        negativeFeedback: DailyPicksNegativeFeedback,
        userPreferences: DailyPicksUserPreferences = .empty,
        statSnapshots: [String: [DailyPicksStatSample]],
        videoTagCache: [String: [String]],
        archivedHistorySignals: [DailyPicksSignalEntry],
        weeklyReports: [DailyPicksWeeklyReport],
        lastViewedWeeklyReportKey: String?
    ) {
        self.formatVersion = formatVersion
        self.exportedAt = exportedAt
        self.appVersion = appVersion
        self.negativeFeedback = negativeFeedback
        self.userPreferences = userPreferences
        self.statSnapshots = statSnapshots
        self.videoTagCache = videoTagCache
        self.archivedHistorySignals = archivedHistorySignals
        self.weeklyReports = weeklyReports
        self.lastViewedWeeklyReportKey = lastViewedWeeklyReportKey
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decode(Int.self, forKey: .formatVersion)
        exportedAt = try c.decode(Date.self, forKey: .exportedAt)
        appVersion = try c.decode(String.self, forKey: .appVersion)
        negativeFeedback = try c.decode(DailyPicksNegativeFeedback.self, forKey: .negativeFeedback)
        userPreferences =
            (try? c.decodeIfPresent(DailyPicksUserPreferences.self, forKey: .userPreferences)) ?? .empty
        statSnapshots = try c.decode([String: [DailyPicksStatSample]].self, forKey: .statSnapshots)
        videoTagCache = try c.decode([String: [String]].self, forKey: .videoTagCache)
        archivedHistorySignals = try c.decode([DailyPicksSignalEntry].self, forKey: .archivedHistorySignals)
        weeklyReports = try c.decode([DailyPicksWeeklyReport].self, forKey: .weeklyReports)
        lastViewedWeeklyReportKey = try c.decodeIfPresent(String.self, forKey: .lastViewedWeeklyReportKey)
    }

    func encodeJSONData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    static func decodeJSONData(_ data: Data) throws -> DailyPicksBackupArchive {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let normalizedData = SettingsBackupService.strippingUTF8BOM(from: data)
        let archive = try decoder.decode(DailyPicksBackupArchive.self, from: normalizedData)
        guard archive.formatVersion >= 1, archive.formatVersion <= currentFormatVersion else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return archive
    }
}

nonisolated struct DailyPicksBackupImportSummary: Equatable, Sendable {
    let weeklyReportCount: Int
    let historySignalCount: Int
    let snapshotBVIDCount: Int
    let tagBVIDCount: Int
    let negativeAdjustmentCount: Int
}
