import Foundation
import UIKit

enum AccountLibraryKind: Hashable, Identifiable {
    case history, favorites, watchLater
    var id: Self { self }
    private var meta:
        (title: String, icon: String, timestamp: String, empty: String, loggedOut: String, moreName: String)
    {
        switch self {
        case .history: ("观看记录", "clock.arrow.circlepath", "最近观看", "账号里还没有观看记录", "登录后同步账号观看记录", "观看记录")
        case .favorites: ("账号收藏", "star", "收藏时间", "账号收藏夹还没有内容", "登录后同步账号收藏", "收藏")
        case .watchLater: ("稍后再看", "clock.badge.checkmark", "添加时间", "稍后再看里还没有视频", "登录后同步稍后再看", "稍后再看")
        }
    }
    var title: String { meta.title }
    var accessibilityKey: String {
        switch self {
        case .history: "history"
        case .favorites: "favorites"
        case .watchLater: "watchLater"
        }
    }
    var systemImage: String { meta.icon }
    var timestampTitle: String { meta.timestamp }
    var emptyTitle: String { meta.empty }
    var loggedOutTitle: String { meta.loggedOut }
    var loadingTitle: String { "正在同步\(meta.title)" }
    var errorTitle: String { "\(meta.title)同步失败" }
    var loadMoreTitle: String { "正在加载更多\(meta.moreName)" }
    var loadMoreErrorTitle: String { "更多\(meta.moreName)加载失败" }
}

nonisolated enum AccountLibraryPresentationPolicy {
    static let minimumControlSide: CGFloat = 44
    static let showsCoverDurationMicroCapsule = true

    static func unreadBadgeBackgroundUIColor() -> UIColor {
        AccountMessagePresentationPolicy.unreadBadgeBackgroundUIColor()
    }

    static func resumeProgressLabel(resumeTime: TimeInterval, totalDuration: Int?) -> String {
        let current = BiliFormatters.duration(Int(resumeTime))
        if let totalDuration, totalDuration > 0, totalDuration >= Int(resumeTime) {
            return "看到 \(current) / \(BiliFormatters.duration(totalDuration))"
        }
        return "看到 \(current)"
    }

    static func showsAddToWatchLaterContextAction(isWatchLaterList: Bool, aid: Int?) -> Bool {
        !isWatchLaterList && (aid ?? 0) > 0
    }
}

nonisolated enum AccountHistoryFilter: String, CaseIterable, Identifiable {
    case all, video, pgc
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "全部"
        case .video: "视频"
        case .pgc: "番剧"
        }
    }
    var emptyTitle: String {
        switch self {
        case .all: "已加载的观看记录中没有匹配结果"
        case .video: "已加载的观看记录中没有普通视频"
        case .pgc: "已加载的观看记录中没有番剧记录"
        }
    }
    func includes(_ entry: AccountVideoEntry) -> Bool {
        switch self {
        case .all: true
        case .video: !entry.isPGCHistoryEntry
        case .pgc: entry.isPGCHistoryEntry
        }
    }
}

nonisolated enum AccountHistoryDateBucket: String, CaseIterable, Identifiable, Hashable {
    case today, yesterday, earlier
    var id: String { rawValue }
    var title: String {
        switch self {
        case .today: "今天"
        case .yesterday: "昨天"
        case .earlier: "更早"
        }
    }
}

nonisolated struct AccountHistorySectionGroup: Identifiable, Equatable {
    let bucket: AccountHistoryDateBucket
    let items: [AccountVideoEntry]
    var id: AccountHistoryDateBucket { bucket }
}

nonisolated struct AccountHistoryDayAnchor: Equatable {
    let startOfToday: Date
    let startOfYesterday: Date
    let startOfTomorrow: Date

    static func make(now: Date = Date(), calendar: Calendar = .current) -> AccountHistoryDayAnchor {
        let startOfToday = calendar.startOfDay(for: now)
        let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday)
            ?? startOfToday.addingTimeInterval(-86_400)
        let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday)
            ?? startOfToday.addingTimeInterval(86_400)
        return AccountHistoryDayAnchor(
            startOfToday: startOfToday,
            startOfYesterday: startOfYesterday,
            startOfTomorrow: startOfTomorrow)
    }

    func bucket(for date: Date) -> AccountHistoryDateBucket {
        if date >= startOfToday && date < startOfTomorrow { return .today }
        if date >= startOfYesterday && date < startOfToday { return .yesterday }
        return .earlier
    }
}

nonisolated struct AccountHistoryPreparedRow: Identifiable, Equatable {
    let entry: AccountVideoEntry
    let bucket: AccountHistoryDateBucket
    let formattedTimestamp: String
    let canDeleteBase: Bool
    var id: String { entry.id }
}

nonisolated struct AccountHistoryPreparedSection: Identifiable, Equatable {
    let bucket: AccountHistoryDateBucket
    let rows: [AccountHistoryPreparedRow]
    var id: AccountHistoryDateBucket { bucket }
}

nonisolated struct AccountHistorySectionSnapshot: Equatable {
    let visibleCount: Int
    let sections: [AccountHistoryPreparedSection]
    let prefetchTriggerIDs: Set<String>
    let isFilteringOrSearching: Bool

    static let empty = AccountHistorySectionSnapshot(
        visibleCount: 0, sections: [], prefetchTriggerIDs: [], isFilteringOrSearching: false)
}

nonisolated enum AccountHistoryPaginationPolicy {
    static let pageSize = 30
    static let prefetchThreshold = 6

    static func filterKey(filter: AccountHistoryFilter, query: String) -> String {
        "\(filter.rawValue)|\(query.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    static func prefetchTriggerIDs(
        for visibleIDs: [String],
        threshold: Int = prefetchThreshold
    ) -> Set<String> {
        guard !visibleIDs.isEmpty, threshold > 0 else { return [] }
        let startIndex = max(0, visibleIDs.count - threshold)
        return Set(visibleIDs[startIndex...])
    }

    static func shouldTriggerPrefetch(
        currentID: String,
        prefetchTriggerIDs: Set<String>,
        isFilteringOrSearching: Bool,
        isAutoLoadPausedForFilter: Bool,
        hasMore: Bool,
        isLoading: Bool
    ) -> Bool {
        guard hasMore, !isLoading else { return false }
        if isFilteringOrSearching && isAutoLoadPausedForFilter { return false }
        return prefetchTriggerIDs.contains(currentID)
    }

    static func shouldPauseAutoLoadAfterAppend(
        isFilteringOrSearching: Bool,
        matchedNewItemCount: Int
    ) -> Bool {
        isFilteringOrSearching && matchedNewItemCount == 0
    }
}

nonisolated enum AccountHistoryPresentationPolicy {
    static func dateBucket(
        for date: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> AccountHistoryDateBucket {
        AccountHistoryDayAnchor.make(now: now, calendar: calendar).bucket(for: date)
    }

    static func groupedSections(
        from entries: [AccountVideoEntry],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [AccountHistorySectionGroup] {
        let anchor = AccountHistoryDayAnchor.make(now: now, calendar: calendar)
        var todayItems: [AccountVideoEntry] = []
        var yesterdayItems: [AccountVideoEntry] = []
        var earlierItems: [AccountVideoEntry] = []
        for entry in entries {
            switch anchor.bucket(for: entry.savedAt) {
            case .today: todayItems.append(entry)
            case .yesterday: yesterdayItems.append(entry)
            case .earlier: earlierItems.append(entry)
            }
        }
        var result: [AccountHistorySectionGroup] = []
        if !todayItems.isEmpty { result.append(AccountHistorySectionGroup(bucket: .today, items: todayItems)) }
        if !yesterdayItems.isEmpty {
            result.append(AccountHistorySectionGroup(bucket: .yesterday, items: yesterdayItems))
        }
        if !earlierItems.isEmpty { result.append(AccountHistorySectionGroup(bucket: .earlier, items: earlierItems)) }
        return result
    }

    static func makePreparedRow(
        for entry: AccountVideoEntry,
        anchor: AccountHistoryDayAnchor,
        timestampTitle: String,
        timeString: (Date) -> String,
        fullDateTimeString: (Date) -> String
    ) -> AccountHistoryPreparedRow {
        let bucket = anchor.bucket(for: entry.savedAt)
        let formatted = rowTimestampText(
            title: timestampTitle,
            savedAt: entry.savedAt,
            bucket: bucket,
            timeString: bucket == .earlier ? "" : timeString(entry.savedAt),
            fullDateTimeString: bucket == .earlier ? fullDateTimeString(entry.savedAt) : "")
        return AccountHistoryPreparedRow(
            entry: entry,
            bucket: bucket,
            formattedTimestamp: formatted,
            canDeleteBase: entry.historyDeleteKID != nil)
    }

    static func makeSnapshot(
        preparedRows: [AccountHistoryPreparedRow],
        filter: AccountHistoryFilter,
        query: String
    ) -> AccountHistorySectionSnapshot {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let isFilteringOrSearching = filter != .all || !trimmed.isEmpty
        var todayRows: [AccountHistoryPreparedRow] = []
        var yesterdayRows: [AccountHistoryPreparedRow] = []
        var earlierRows: [AccountHistoryPreparedRow] = []
        var visibleIDs: [String] = []
        visibleIDs.reserveCapacity(preparedRows.count)

        for row in preparedRows {
            if filter != .all && !filter.includes(row.entry) { continue }
            if !trimmed.isEmpty {
                let entry = row.entry
                let matches = entry.title.localizedStandardContains(trimmed)
                    || (entry.owner?.name.localizedStandardContains(trimmed) ?? false)
                    || entry.bvid.localizedStandardContains(trimmed)
                if !matches { continue }
            }
            visibleIDs.append(row.id)
            switch row.bucket {
            case .today: todayRows.append(row)
            case .yesterday: yesterdayRows.append(row)
            case .earlier: earlierRows.append(row)
            }
        }

        var sections: [AccountHistoryPreparedSection] = []
        if !todayRows.isEmpty { sections.append(AccountHistoryPreparedSection(bucket: .today, rows: todayRows)) }
        if !yesterdayRows.isEmpty {
            sections.append(AccountHistoryPreparedSection(bucket: .yesterday, rows: yesterdayRows))
        }
        if !earlierRows.isEmpty { sections.append(AccountHistoryPreparedSection(bucket: .earlier, rows: earlierRows)) }
        return AccountHistorySectionSnapshot(
            visibleCount: visibleIDs.count,
            sections: sections,
            prefetchTriggerIDs: AccountHistoryPaginationPolicy.prefetchTriggerIDs(for: visibleIDs),
            isFilteringOrSearching: isFilteringOrSearching)
    }

    static func filterAndSearch(
        entries: [AccountVideoEntry],
        filter: AccountHistoryFilter,
        query: String
    ) -> [AccountVideoEntry] {
        let filtered = filter == .all ? entries : entries.filter { filter.includes($0) }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return filtered }
        return LibraryVideoOrder.original.arrange(filtered, query: trimmed)
    }

    static func deleteKID(
        historyBusiness: String?,
        historyOID: Int?,
        rawKID: String?,
        aid: Int?,
        pgcSeasonID: Int?,
        pgcEpisodeID: Int?
    ) -> String? {
        if let rawKID = rawKID?.trimmedNil { return rawKID }
        if let business = historyBusiness?.trimmedNil?.lowercased(), let oid = historyOID, oid > 0 {
            return "\(business)_\(oid)"
        }
        if let aid, aid > 0 { return "archive_\(aid)" }
        if let seasonID = pgcSeasonID, seasonID > 0 { return "pgc_\(seasonID)" }
        if let episodeID = pgcEpisodeID, episodeID > 0 { return "pgc_\(episodeID)" }
        return nil
    }

    static func rowTimestampText(
        title: String,
        savedAt: Date,
        bucket: AccountHistoryDateBucket,
        timeString: String,
        fullDateTimeString: String
    ) -> String {
        switch bucket {
        case .today, .yesterday: "\(title) \(timeString)"
        case .earlier: "\(title) \(fullDateTimeString)"
        }
    }
}

nonisolated enum WatchLaterViewingFilter: String, CaseIterable, Identifiable {
    case all, resumable, completed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "全部"
        case .resumable: "可继续观看"
        case .completed: "已看完"
        }
    }
    var emptyTitle: String {
        switch self {
        case .all: "已加载的稍后再看中没有匹配结果"
        case .resumable: "已加载的内容中没有可继续观看的视频"
        case .completed: "已加载的内容中没有已看完的视频"
        }
    }
    func includes(_ entry: AccountVideoEntry) -> Bool {
        switch self {
        case .all: true
        case .resumable: entry.resumeTime != nil
        case .completed: entry.playbackProgress.map { $0 >= 1 } ?? false
        }
    }
}

nonisolated enum LibraryVideoOrder: String, CaseIterable, Identifiable {
    case original, titleAscending, shortestFirst, longestFirst
    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: "默认顺序"
        case .titleAscending: "按标题排序"
        case .shortestFirst: "时长从短到长"
        case .longestFirst: "时长从长到短"
        }
    }
    func arrange(_ entries: [AccountVideoEntry], query: String = "") -> [AccountVideoEntry] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if self == .original && query.isEmpty { return entries }
        let matches = entries.enumerated().filter { _, item in
            query.isEmpty || item.title.localizedStandardContains(query)
                || (item.owner?.name.localizedStandardContains(query) ?? false)
                || item.bvid.localizedStandardContains(query)
        }
        guard self != .original else { return matches.map(\.element) }
        return matches.sorted { lhs, rhs in
            switch self {
            case .original: return lhs.offset < rhs.offset
            case .titleAscending:
                let comparison = lhs.element.title.localizedStandardCompare(rhs.element.title)
                return comparison == .orderedSame ? lhs.offset < rhs.offset : comparison == .orderedAscending
            case .shortestFirst, .longestFirst:
                let left = lhs.element.duration.flatMap { $0 > 0 ? $0 : nil }
                let right = rhs.element.duration.flatMap { $0 > 0 ? $0 : nil }
                switch (left, right) {
                case (.some(let left), .some(let right)):
                    return left == right
                        ? lhs.offset < rhs.offset : (self == .shortestFirst ? left < right : left > right)
                case (.some, .none): return true
                case (.none, .some): return false
                case (.none, .none): return lhs.offset < rhs.offset
                }
            }
        }.map(\.element)
    }
}

nonisolated enum AccountLibraryToolbarPolicy {
    static func isRefreshDisabled(isLoggedIn: Bool, isLoading: Bool) -> Bool {
        !isLoggedIn || isLoading
    }
}

nonisolated enum LibraryVideoManagementAction: Equatable {
    case remove
    case copy(Int)
    case move(Int)
}

nonisolated struct LibraryBatchResult: Equatable {
    var completed = 0
    var copiedButNotRemoved = 0
    var failure: String?
    var message: String {
        var lines = ["已完成 \(completed) 项"]
        if copiedButNotRemoved > 0 { lines.append("\(copiedButNotRemoved) 项已加入目标收藏夹，但未能从来源移除") }
        if let failure { lines.append("其余操作未完成：\(failure)") }
        return lines.joined(separator: "\n")
    }
}

nonisolated struct LibraryBatchProgress {
    let completed, total: Int
    let stage: String
}

nonisolated enum AccountLibrarySwipeRemovalPolicy {
    static let allowsFullSwipe = false
}

nonisolated enum FavoriteFolderRowPolicy {
    static func statusSummary(isDefault: Bool, hasAttr: Bool, isPrivate: Bool) -> String {
        let privacy = hasAttr ? (isPrivate ? "私密" : "公开") : "状态未知"
        return isDefault ? "默认 · \(privacy)" : privacy
    }
}

nonisolated enum FavoriteFolderEditorPolicy {
    static func canSave(
        isEditingExisting: Bool,
        title: String,
        intro: String,
        isPrivate: Bool,
        originalTitle: String?,
        originalIntro: String?,
        originalIsPrivate: Bool?,
        isLoading: Bool,
        isBusy: Bool,
        hasContext: Bool
    ) -> Bool {
        guard !isLoading, !isBusy, hasContext else { return false }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return false }
        guard isEditingExisting else { return true }
        let baselineTitle = (originalTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let baselineIntro = originalIntro ?? ""
        let baselinePrivate = originalIsPrivate ?? false
        return trimmedTitle != baselineTitle || intro != baselineIntro || isPrivate != baselinePrivate
    }
}

nonisolated enum FavoriteFolderSortPolicy {
    static func canSave(originalIDs: [Int], orderedIDs: [Int], isBusy: Bool, hasContext: Bool) -> Bool {
        !isBusy && hasContext && !orderedIDs.isEmpty && orderedIDs != originalIDs
    }
}

nonisolated enum AccountLibraryFeedbackPolicy {
    static func usesBlockingAlert(isError: Bool, retryCount: Int) -> Bool {
        isError || retryCount > 0
    }
}

struct FavoriteFolderRoute: Hashable { let folder: FavoriteFolder }

nonisolated enum FavoriteFolderPaginationPolicy {
    static let prefetchThreshold = 6

    static func prefetchTriggerIDs(
        for visibleIDs: [String],
        threshold: Int = prefetchThreshold
    ) -> Set<String> {
        AccountHistoryPaginationPolicy.prefetchTriggerIDs(for: visibleIDs, threshold: threshold)
    }

    static func shouldTriggerPrefetch(
        currentID: String,
        prefetchTriggerIDs: Set<String>,
        usesLocalArrangement: Bool,
        hasMore: Bool,
        isLoading: Bool
    ) -> Bool {
        guard !usesLocalArrangement, hasMore, !isLoading else { return false }
        return prefetchTriggerIDs.contains(currentID)
    }
}

nonisolated struct FavoriteFolderContentSnapshot: Equatable {
    let entries: [AccountVideoEntry]
    let prefetchTriggerIDs: Set<String>
    let usesLocalArrangement: Bool

    static let empty = FavoriteFolderContentSnapshot(
        entries: [], prefetchTriggerIDs: [], usesLocalArrangement: false)
}
