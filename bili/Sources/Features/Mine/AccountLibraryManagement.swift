import Combine
import Foundation
import SwiftUI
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

struct AccountLibraryButtonRow: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let title: String
    let systemImage: String
    let badgeText: String?
    var iconBackgroundColor: Color? = nil
    init(title: String, systemImage: String, badgeText: String? = nil, iconBackgroundColor: Color? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.badgeText = badgeText
        self.iconBackgroundColor = iconBackgroundColor
    }
    var body: some View {
        HStack(spacing: SettingsRowIconBadge.titleSpacing) {
            if let iconBackgroundColor {
                SettingsRowIconBadge(systemImage: systemImage, color: iconBackgroundColor)
            } else {
                Image(systemName: systemImage).font(.system(size: 16, weight: .semibold)).foregroundStyle(appTintColor)
                    .frame(width: SettingsRowIconBadge.sideLength, height: SettingsRowIconBadge.sideLength)
                    .accessibilityHidden(true)
            }
            Text(title).appTypography(.settingsRow, fallback: .subheadline).foregroundStyle(.primary)
            Spacer(minLength: 8)
            if let badgeText {
                Text(badgeText).appTypography(.badge, fallback: .caption2.weight(.bold)).foregroundStyle(.white)
                    .monospacedDigit().padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20).background(
                        Color(uiColor: AccountLibraryPresentationPolicy.unreadBadgeBackgroundUIColor()), in: Capsule()
                    ).accessibilityLabel("\(badgeText) 条未读")
            }
        }
    }
}

struct LibraryEmptyRow: View {
    let title, systemImage: String
    var body: some View {
        Label(title, systemImage: systemImage).font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6)
    }
}

struct LibraryLoadingRow: View {
    let title: String
    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(title).font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide, alignment: .leading)
    }
}

private struct HistoryLoadMoreFooterRow: View {
    let loadMoreState: LoadingState
    let refreshErrorMessage: String?
    let hasMore: Bool
    let isAutoLoadPausedForFilter: Bool
    let isFilteringOrSearching: Bool
    let loadMoreTitle: String
    let loadMoreErrorTitle: String
    let refreshErrorTitle: String
    let onRetryRefresh: () -> Void
    let onTriggerLoadMore: (Bool) -> Void

    var body: some View {
        Group {
            if loadMoreState.isLoading {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(loadMoreTitle).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
            } else if let refreshErrorMessage {
                LibraryErrorRow(title: refreshErrorTitle, message: refreshErrorMessage, retry: onRetryRefresh)
            } else if case .failed(let message) = loadMoreState {
                LibraryErrorRow(title: loadMoreErrorTitle, message: message) { onTriggerLoadMore(true) }
            } else if hasMore {
                if isFilteringOrSearching && isAutoLoadPausedForFilter {
                    Button {
                        Haptics.light()
                        onTriggerLoadMore(true)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.down.circle")
                            Text("继续加载更早记录")
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library.history.loadMore.manual")
                } else {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(loadMoreTitle).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
                    .onAppear { onTriggerLoadMore(false) }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
    }
}

struct LibraryLoadMoreTriggerRow: View {
    let title: String
    let loadMore: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle")
            Text(title)
        }.font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 8).onAppear(
            perform: loadMore)
    }
}

struct LibraryErrorRow: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let title, message: String
    let retry: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: "exclamationmark.circle.fill").font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Button {
                Haptics.light()
                retry()
            } label: {
                Label("重试", systemImage: "arrow.clockwise").font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .frame(minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(appTintColor)
        }.padding(.vertical, 6)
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

private struct AccountLibraryRefreshToolbarButton: View {
    let isLoggedIn: Bool
    let isLoading: Bool
    let action: () async -> Void

    var body: some View {
        Button {
            Haptics.light()
            Task { await action() }
        } label: {
            if isLoading {
                ProgressView().controlSize(.small)
            } else {
                Label("刷新", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
            }
        }
        .tint(.primary)
        .foregroundStyle(.primary)
        .accessibilityLabel("刷新")
        .disabled(AccountLibraryToolbarPolicy.isRefreshDisabled(isLoggedIn: isLoggedIn, isLoading: isLoading))
    }
}

private struct AccountLibraryToastOverlayModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var notice: SearchActionFeedbackNotice?

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let notice {
                AccountLibraryToastBanner(message: notice.message, isSuccess: notice.isSuccess) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { self.notice = nil }
                }
            }
        }
    }
}

struct LibraryVideoSortMenu: View {
    @Binding var order: LibraryVideoOrder
    let identifier: String
    var body: some View {
        Menu {
            Picker(
                "排序",
                selection: Binding(
                    get: { order },
                    set: { next in
                        Haptics.light()
                        order = next
                    })
            ) {
                ForEach(LibraryVideoOrder.allCases) { option in Text(option.title).tag(option) }
            }
        } label: {
            Label("排序", systemImage: "arrow.up.arrow.down").labelStyle(.iconOnly)
                .foregroundStyle(.primary)
                .frame(
                    minWidth: AccountLibraryPresentationPolicy.minimumControlSide,
                    minHeight: AccountLibraryPresentationPolicy.minimumControlSide
                )
                .contentShape(Rectangle())
        }.buttonStyle(.borderless).tint(.primary).foregroundStyle(.primary).accessibilityIdentifier(identifier).accessibilityValue(order.title)
    }
}

struct LibrarySearchField: View {
    @Binding var text: String
    let prompt: String
    let identifier: String
    @FocusState private var isFocused: Bool
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(prompt, text: $text).focused($isFocused).submitLabel(.search).onSubmit { isFocused = false }
                .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier(identifier)
            if !text.isEmpty {
                Button {
                    Haptics.light()
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(
                            minWidth: AccountLibraryPresentationPolicy.minimumControlSide,
                            minHeight: AccountLibraryPresentationPolicy.minimumControlSide
                        )
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("清除搜索")
            }
        }
    }
}

enum LibraryVideoDateFormatter {
    @MainActor private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()
    @MainActor private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
    @MainActor static func string(from date: Date) -> String { formatter.string(from: date) }
    @MainActor static func timeString(from date: Date) -> String { timeFormatter.string(from: date) }
}

struct LibraryVideoRow: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
    let item: AccountVideoEntry
    let timestampTitle: String
    var badgeText: String? = nil
    var formattedTimestampOverride: String? = nil
    var body: some View {
        let urlString = item.pic?.normalizedBiliURL()
        let totalDuration = item.duration ?? item.playbackDuration.map(Int.init)
        let coverDurationText = (totalDuration ?? 0) > 0 ? BiliFormatters.duration(totalDuration) : ""
        let coverSize = videoCoverAspectRatio.libraryRowCoverSize
        let thumbnailHeight = Int(videoCoverAspectRatio.height(forWidth: 288))
        let displayTimestamp =
            formattedTimestampOverride ?? "\(timestampTitle) \(LibraryVideoDateFormatter.string(from: item.savedAt))"
        let displayBadge = badgeText?.trimmedNil
        HStack(spacing: 10) {
            CachedRemoteImage(
                url: urlString.flatMap { URL(string: $0.biliCoverThumbnailURL(width: 288, height: thumbnailHeight)) },
                fallbackURL: urlString.flatMap(URL.init(string:)), targetPixelSize: 288
            ) { image in
                image.resizable().scaledToFill().frame(width: coverSize.width, height: coverSize.height).clipped()
            } placeholder: {
                BiliMediaPlaceholder(style: .video, phase: .loading, iconSize: 16)
            }.frame(width: coverSize.width, height: coverSize.height).overlay(alignment: .bottomTrailing) {
                if AccountLibraryPresentationPolicy.showsCoverDurationMicroCapsule, !coverDurationText.isEmpty {
                    VideoCoverDurationBadge(coverDurationText, maxWidth: 74, style: .lightweight)
                        .padding(4)
                }
            }.videoCoverSurface(cornerRadius: 8, shadowLevel: .subtle)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                if let displayBadge {
                    HStack(spacing: 6) {
                        Text(displayBadge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(softBadgeTextColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(appTintColor.opacity(0.12), in: Capsule())
                        if let ownerName = item.owner?.name, !ownerName.isEmpty {
                            Text(ownerName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                } else if let ownerName = item.owner?.name, !ownerName.isEmpty {
                    Text(ownerName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(BiliFormatters.compactCount(item.stat?.view), systemImage: "play.rectangle")
                            .monospacedDigit()
                        Text(displayTimestamp)
                            .monospacedDigit()
                    }.font(.caption2).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 8) {
                        Label(BiliFormatters.compactCount(item.stat?.view), systemImage: "play.rectangle")
                            .monospacedDigit()
                        Text(displayTimestamp)
                            .monospacedDigit()
                    }.font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                if let resumeTime = item.resumeTime {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(
                            AccountLibraryPresentationPolicy.resumeProgressLabel(
                                resumeTime: resumeTime, totalDuration: totalDuration)
                        ).font(.caption2.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(appTintColor)
                        if let progress = item.playbackProgress { ProgressView(value: progress).tint(appTintColor) }
                    }
                }
            }
        }.padding(.vertical, 3)
    }
}

struct FavoriteFolderRow: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let folder: FavoriteFolder
    var showsStatus = false
    var showsDisclosureIndicator = true
    var body: some View {
        HStack(spacing: 10) {
            folderCover
            VStack(alignment: .leading, spacing: 4) {
                Text(folder.displayTitle).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(2)
                if showsStatus {
                    Text(
                        FavoriteFolderRowPolicy.statusSummary(
                            isDefault: folder.isDefaultFolder, hasAttr: folder.attr != nil,
                            isPrivate: folder.isPrivateFolder)
                    ).font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Label("\(folder.mediaCount ?? 0) 个内容", systemImage: "play.rectangle.stack").monospacedDigit()
                    if folder.isFavorited {
                        Label("已收藏当前视频", systemImage: "star.fill").foregroundStyle(appTintColor)
                    }
                }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let intro = folder.intro?.trimmingCharacters(in: .whitespacesAndNewlines), !intro.isEmpty {
                    Text(intro).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if showsDisclosureIndicator {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }.padding(.vertical, 3)
    }
    @ViewBuilder private var folderCover: some View {
        if let cover = folder.cover?.normalizedBiliURL(),
            let url = URL(string: cover.biliCoverThumbnailURL(width: 240, height: 240))
        {
            CachedRemoteImage(url: url, fallbackURL: URL(string: cover), targetPixelSize: 240) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                folderPlaceholder
            }.frame(width: 54, height: 54).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .mediaShadow(.subtle)
        } else {
            folderPlaceholder
        }
    }
    private var folderPlaceholder: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(appTintColor.opacity(0.12)).frame(
            width: 54, height: 54
        ).overlay { Image(systemName: "folder.fill").font(.title3.weight(.semibold)).foregroundStyle(appTintColor) }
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

private struct AccountLibraryToastBanner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let message: String
    var isSuccess: Bool = true
    let onDismiss: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(isSuccess ? Color.green : Color.orange)
                .accessibilityHidden(true)
            Text(message).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("关闭提示")
        }.padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 4)
            .biliGlassEffect(in: Capsule())
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            .accessibilityIdentifier("library.manage.toast")
            .task(id: message) {
                AccessibilityNotification.Announcement(message).post()
                guard !UIAccessibility.isVoiceOverRunning, !UIAccessibility.isSwitchControlRunning else { return }
                try? await Task.sleep(for: .seconds(isSuccess ? 2.6 : 4.2))
                guard !Task.isCancelled else { return }
                onDismiss()
            }
    }
}

private struct ConditionalSearchableModifier: ViewModifier {
    let isEnabled: Bool
    @Binding var text: String
    let prompt: String
    func body(content: Content) -> some View {
        if isEnabled {
            content.searchable(text: $text, prompt: prompt)
        } else {
            content
        }
    }
}

@MainActor final class AccountLibraryManagementController: ObservableObject {
    @Published private(set) var isBusy = false
    @Published private(set) var batchProgress: LibraryBatchProgress?
    @Published var message: String?
    @Published var lastMessageIsError = false
    @Published private var pendingRetry: PendingRetry?
    private(set) var displayedContexts: [BiliAccountPurpose: LibraryManagementContext] = [:]
    let api: BiliAPIClient
    private struct Step {
        let aids: [Int]
        var action: LibraryVideoManagementAction
        var copiedToTarget = false
    }
    private struct PendingRetry {
        let source: FavoriteFolder?
        let context: LibraryManagementContext
        let steps: [Step]
    }
    init(api: BiliAPIClient) { self.api = api }
    func setDisplayedContext(_ snapshot: BiliAPIClient.RequestSnapshot, purpose: BiliAccountPurpose) {
        if let retry = pendingRetry, retry.context.purpose == purpose,
            retry.context.snapshot.currentUserMID != snapshot.currentUserMID
                || retry.context.snapshot.cookieHeader != snapshot.cookieHeader
                || retry.context.snapshot.playbackCredentialVersion != snapshot.playbackCredentialVersion
        {
            pendingRetry = nil
        }
        displayedContexts[purpose] = LibraryManagementContext(purpose: purpose, snapshot: snapshot)
    }
    func clearDisplayedContext(purpose: BiliAccountPurpose) {
        displayedContexts[purpose] = nil
        if pendingRetry?.context.purpose == purpose { pendingRetry = nil }
    }
    func retryItemCount(source: FavoriteFolder?) -> Int {
        guard let retry = pendingRetry, retry.source?.id == source?.id else { return 0 }
        return retry.steps.reduce(0) { $0 + $1.aids.count }
    }
    func retryUnfinished(source: FavoriteFolder?) async {
        guard !isBusy, let retry = pendingRetry, retry.source?.id == source?.id else { return }
        pendingRetry = nil
        await execute(steps: retry.steps, source: retry.source, context: retry.context)
    }
    func perform(entries: [AccountVideoEntry], source: FavoriteFolder?, action: LibraryVideoManagementAction) async {
        guard !isBusy, !entries.isEmpty else { return }
        pendingRetry = nil
        guard let context = displayedContexts[source == nil ? .historyRead : .interaction] else {
            lastMessageIsError = true
            message = "操作已停止或账号已切换，请检查列表状态"
            return
        }
        let aids = Array(Set(entries.compactMap(\.aid).filter { $0 > 0 })).sorted()
        guard aids.count == entries.count else {
            lastMessageIsError = true
            message = "选择包含无法管理的视频，请重新选择"
            return
        }
        let steps = stride(from: 0, to: aids.count, by: 20).map { start in
            Step(aids: Array(aids[start..<min(start + 20, aids.count)]), action: action)
        }
        await execute(steps: steps, source: source, context: context)
    }
    private func execute(steps: [Step], source: FavoriteFolder?, context: LibraryManagementContext) async {
        isBusy = true
        message = nil
        lastMessageIsError = false
        defer {
            isBusy = false
            batchProgress = nil
        }
        var remaining = steps
        let total = steps.reduce(0) { $0 + $1.aids.count }
        var result = LibraryBatchResult()
        do {
            guard await api.isCurrentLibraryContext(context) else { throw CancellationError() }
            if let source, !source.canManage(accountMID: context.snapshot.currentUserMID) {
                throw BiliAPIError.api(code: -400, message: "没有管理该收藏夹的权限")
            }
            while let step = remaining.first {
                try Task.checkCancellation()
                let stage: String =
                    switch step.action {
                    case .remove: step.copiedToTarget ? "正在从来源收藏夹移除" : "正在移除"
                    case .copy: "正在复制到目标收藏夹"
                    case .move: "正在加入目标收藏夹"
                    }
                batchProgress = LibraryBatchProgress(completed: result.completed, total: total, stage: stage)
                switch step.action {
                case .remove:
                    if let source {
                        try await api.changeFavoriteResources(
                            aids: step.aids, removeFolderID: source.id, context: context)
                    } else {
                        try await api.removeWatchLater(aids: step.aids, context: context)
                    }
                case .copy(let target), .move(let target):
                    guard let source, target != source.id else { throw BiliAPIError.missingPayload }
                    try await api.changeFavoriteResources(aids: step.aids, addFolderID: target, context: context)
                    if case .move = step.action {
                        remaining[0].action = .remove
                        remaining[0].copiedToTarget = true
                        try Task.checkCancellation()
                        batchProgress = LibraryBatchProgress(
                            completed: result.completed, total: total, stage: "正在从来源收藏夹移除")
                        try await api.changeFavoriteResources(
                            aids: step.aids, removeFolderID: source.id, context: context)
                    }
                }
                result.completed += step.aids.count
                remaining.removeFirst()
                batchProgress = LibraryBatchProgress(completed: result.completed, total: total, stage: stage)
            }
        } catch {
            result.copiedButNotRemoved = remaining.filter(\.copiedToTarget).reduce(0) { $0 + $1.aids.count }
            let contextIsCurrent = await api.isCurrentLibraryContext(context)
            let stopped = error is CancellationError || Task.isCancelled || !contextIsCurrent
            result.failure = stopped ? "操作已停止或账号已切换，请检查列表状态" : error.localizedDescription
            if !stopped, !remaining.isEmpty {
                pendingRetry = PendingRetry(source: source, context: context, steps: remaining)
            }
        }
        lastMessageIsError = result.failure != nil || result.copiedButNotRemoved > 0
        message = result.message
    }
    func mutate(purpose: BiliAccountPurpose, operation: (LibraryManagementContext) async throws -> Void) async -> Bool {
        guard !isBusy else { return false }
        pendingRetry = nil
        isBusy = true
        defer { isBusy = false }
        do {
            let context = try await api.libraryManagementContext(purpose: purpose)
            try await operation(context)
            lastMessageIsError = false
            message = "操作完成"
            return true
        } catch {
            lastMessageIsError = true
            message = error is CancellationError ? "账号已切换，已停止操作" : error.localizedDescription
            return false
        }
    }
}

struct AccountLibraryManagedVideoRow: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    let item: AccountVideoEntry
    let timestampTitle: String
    let isEditing, canManage: Bool
    var isWatchLaterList = false
    var isHistoryList = false
    var removalActionTitle = "移除"
    var formattedTimestampOverride: String? = nil
    var onActionFeedback: ((Bool, String) -> Void)? = nil
    let remove: () -> Void
    var body: some View {
        let isSyntheticPGCID = item.bvid.hasPrefix("ep") || item.bvid.hasPrefix("ss")
        let shareURL: URL? = {
            if let episodeID = item.pgcEpisodeID, episodeID > 0 {
                return URL(string: "https://www.bilibili.com/bangumi/play/ep\(episodeID)")
            }
            if !item.bvid.isEmpty, !isSyntheticPGCID {
                return URL(string: "https://www.bilibili.com/video/\(item.bvid)")
            }
            if let seasonID = item.pgcSeasonID, seasonID > 0 {
                return URL(string: "https://www.bilibili.com/bangumi/play/ss\(seasonID)")
            }
            return nil
        }()
        let showsPGCBadge = isHistoryList && item.isPGCHistoryEntry
        let badgeText = showsPGCBadge ? (item.historyBadge?.trimmedNil ?? "番剧") : nil
        let showsAddWatchLater = AccountLibraryPresentationPolicy.showsAddToWatchLaterContextAction(
            isWatchLaterList: isWatchLaterList, aid: item.aid)
        let ownerRoute = item.owner.flatMap { $0.mid > 0 ? $0 : nil }
        Group {
            if isEditing {
                LibraryVideoRow(
                    item: item, timestampTitle: timestampTitle, badgeText: badgeText,
                    formattedTimestampOverride: formattedTimestampOverride)
            } else {
                VideoRouteLink(item.videoItem) {
                    LibraryVideoRow(
                        item: item, timestampTitle: timestampTitle, badgeText: badgeText,
                        formattedTimestampOverride: formattedTimestampOverride)
                }
            }
        }.tag(item.id).accessibilityIdentifier("library.video.\(item.id)").swipeActions(
            edge: .trailing, allowsFullSwipe: AccountLibrarySwipeRemovalPolicy.allowsFullSwipe
        ) {
            if canManage {
                Button(removalActionTitle, action: remove).tint(.red).accessibilityIdentifier(
                    "library.video.swipeRemove.\(item.id)")
            }
        }.contextMenu {
            if (ownerRoute != nil && openVideoOwnerRoute != nil) || showsAddWatchLater {
                Section {
                    if let ownerRoute, let openVideoOwnerRoute {
                        Button("查看 UP 主空间", systemImage: "person.crop.circle") {
                            openVideoOwnerRoute(ownerRoute)
                        }
                    }
                    if showsAddWatchLater {
                        Button("添加到稍后再看", systemImage: "clock.badge.plus") {
                            Task { await addToWatchLater() }
                        }
                    }
                }
            }
            Section {
                if let shareURL {
                    Button(showsPGCBadge ? "复制链接" : "复制视频链接", systemImage: "link") {
                        copyText(shareURL.absoluteString, message: showsPGCBadge ? "已复制链接" : "已复制视频链接")
                    }
                }
                if !item.bvid.isEmpty && !isSyntheticPGCID {
                    Button("复制 BV 号", systemImage: "doc.on.doc") {
                        copyText(item.bvid, message: "已复制 \(item.bvid)")
                    }
                }
                if let shareURL {
                    ShareLink(item: shareURL) {
                        Label(showsPGCBadge ? "分享" : "分享视频", systemImage: "square.and.arrow.up")
                    }
                }
            }
            if canManage {
                Section {
                    Button(removalActionTitle, systemImage: "trash", role: .destructive, action: remove)
                }
            }
        }
    }
    private func copyText(_ text: String, message: String) {
        UIPasteboard.general.string = text
        Haptics.success()
        AccessibilityNotification.Announcement(message).post()
        onActionFeedback?(true, message)
    }
    private func addToWatchLater() async {
        guard let aid = item.aid, aid > 0 else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            onActionFeedback?(false, "当前视频暂不支持稍后再看")
            return
        }
        do {
            let context = try await dependencies.api.libraryManagementContext(purpose: .historyRead)
            try await dependencies.api.setWatchLater(aid: aid, added: true, context: context)
            Haptics.success()
            onActionFeedback?(true, "已添加到稍后再看")
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            onActionFeedback?(false, error.localizedDescription)
        }
    }
}

struct FavoriteFolderRoute: Hashable { let folder: FavoriteFolder }

private struct AccountLibraryTitleScrollSample: Equatable { let sum, insetsTop: CGFloat }

private struct AccountLibraryNavigationChromeModifier: ViewModifier {
    let title: String
    let isRootTabContent: Bool
    func body(content: Content) -> some View {
        if isRootTabContent {
            content.navigationTitle("").navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbarVisibility(.visible, for: .navigationBar)
        } else {
            content.visibleInlineNavigationTitle(title)
        }
    }
}

struct AccountLibraryVideoManagementModifier: ViewModifier {
    @Environment(\.appThemeTintColor) private var appTintColor
    @ObservedObject var controller: AccountLibraryManagementController
    let enabled: Bool
    let entries: [AccountVideoEntry]
    let source: FavoriteFolder?
    let folders: [FavoriteFolder]
    @Binding var selection: Set<String>
    @Binding var editMode: EditMode
    let reload: () async -> Void
    var isRootTab = false
    @State private var confirmsRemoval = false
    @State private var transferAction: LibraryVideoManagementAction?
    func body(content: Content) -> some View {
        let candidateFolders = folders.filter { $0.id != source?.id }
        let retryCount = controller.retryItemCount(source: source)
        let showsBlockingAlert =
            enabled && controller.message != nil
            && AccountLibraryFeedbackPolicy.usesBlockingAlert(
                isError: controller.lastMessageIsError, retryCount: retryCount)
        let showsToast = enabled && !showsBlockingAlert && controller.message != nil
        return managedBase(content).disabled(controller.isBusy).overlay {
            if enabled, let progress = controller.batchProgress {
                VStack(spacing: 12) {
                    Text(progress.stage).font(.headline).accessibilityIdentifier("library.manage.progress.stage")
                    ProgressView(value: Double(progress.completed), total: Double(progress.total)).tint(appTintColor)
                    Text("已完成 \(progress.completed) / \(progress.total) 项").font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary).accessibilityIdentifier("library.manage.progress.count")
                }.padding(20).frame(maxWidth: 280).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                    .allowsHitTesting(false)
            }
        }.overlay(alignment: .bottom) {
            if showsToast, let text = controller.message {
                AccountLibraryToastBanner(message: text) { controller.message = nil }
            }
        }.confirmationDialog("移除所选的 \(selection.count) 项？", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("移除", role: .destructive) { run(.remove) }.accessibilityIdentifier("library.manage.confirmRemove")
            Button("取消", role: .cancel) {}
        } message: {
            Text(source == nil ? "仅从稍后再看中移除。" : "仅取消当前收藏夹内的收藏，不影响其他收藏夹。")
        }.sheet(isPresented: Binding(get: { transferAction != nil }, set: { if !$0 { transferAction = nil } })) {
            NavigationStack {
                List {
                    ForEach(candidateFolders) { folder in
                        Button {
                            guard let action = transferAction else { return }
                            transferAction = nil
                            if case .move = action { run(.move(folder.id)) } else { run(.copy(folder.id)) }
                        } label: {
                            FavoriteFolderRow(folder: folder)
                        }
                    }
                    if candidateFolders.isEmpty { Text("没有其他收藏夹，请先创建一个收藏夹").foregroundStyle(.secondary) }
                }.appNativeSheetRootChrome(title: "选择目标收藏夹") {
                    transferAction = nil
                }
            }.softTopScrollEdgeContainer().appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
        }.alert(
            "管理结果",
            isPresented: Binding(
                get: { showsBlockingAlert },
                set: { if !$0 { Task { @MainActor in controller.message = nil } } })
        ) {
            if retryCount > 0 {
                Button("重试未完成的 \(retryCount) 项") {
                    controller.message = nil
                    Task {
                        await controller.retryUnfinished(source: source)
                        await reload()
                    }
                }.accessibilityIdentifier("library.manage.retry")
            }
            Button("好") { controller.message = nil }
        } message: {
            Text(controller.message ?? "")
        }.onChange(of: editMode.isEditing ? entries.map(\.id) : []) { _, _ in
            if !selection.isEmpty { selection.formIntersection(selectableIDs) }
        }.onChange(of: editMode) {
            _, mode in if !mode.isEditing { clearSelectionState() }
        }.onChange(of: enabled) { _, value in
            if !value {
                if editMode != .inactive { editMode = .inactive }
                clearSelectionState()
            }
        }.onDisappear {
            if editMode != .inactive { editMode = .inactive }
            if !selection.isEmpty { selection = [] }
        }
    }
    @ViewBuilder private func managedBase(_ content: Content) -> some View {
        if isRootTab {
            content.environment(\.editMode, $editMode).toolbar {
                if enabled {
                    if editMode.isEditing {
                        ToolbarItem(placement: .topBarLeading) {
                            Button(selection.count == selectableIDs.count ? "取消全选" : "全选") {
                                selection = selection.count == selectableIDs.count ? [] : selectableIDs
                            }.tint(.primary).foregroundStyle(.primary).accessibilityIdentifier("library.manage.selectAll")
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("移除", systemImage: "trash", role: .destructive) { confirmsRemoval = true }
                                .disabled(selection.isEmpty).accessibilityIdentifier("library.manage.remove")
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        if controller.isBusy {
                            ProgressView()
                        } else {
                            Button(editMode.isEditing ? "完成" : "选择") {
                                editMode = editMode.isEditing ? .inactive : .active
                            }.tint(.primary).foregroundStyle(.primary).disabled(entries.isEmpty)
                                .accessibilityIdentifier("library.manage.select")
                        }
                    }
                }
            }
        } else {
            content.environment(\.editMode, $editMode).nativeBottomScrollEdgeBlur().nativeBottomScrollEdgeBlurVisibility(
                isHidden: false
            ).bottomBarBackButton(showsToolbar: false).toolbar {
                ToolbarItem(placement: .bottomBar) { BottomBarBackButton() }
                if enabled && editMode.isEditing {
                    ToolbarSpacer(.fixed, placement: .bottomBar)
                } else {
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                }
                if enabled {
                    ToolbarItem(placement: .topBarTrailing) {
                        if controller.isBusy {
                            ProgressView()
                        } else {
                            Button(editMode.isEditing ? "完成" : "选择") {
                                editMode = editMode.isEditing ? .inactive : .active
                            }.tint(.primary).foregroundStyle(.primary).disabled(entries.isEmpty)
                                .accessibilityIdentifier("library.manage.select")
                        }
                    }
                    if editMode.isEditing {
                        ToolbarItemGroup(placement: .bottomBar) {
                            Button(selection.count == selectableIDs.count ? "取消全选" : "全选") {
                                selection = selection.count == selectableIDs.count ? [] : selectableIDs
                            }.tint(.primary).foregroundStyle(.primary).accessibilityIdentifier("library.manage.selectAll")
                            Spacer()
                            if source != nil {
                                Button("复制", systemImage: "doc.on.doc") { transferAction = .copy(0) }
                                    .tint(.primary).foregroundStyle(.primary).disabled(
                                        selection.isEmpty
                                    ).accessibilityIdentifier("library.manage.copy")
                                Button("移动", systemImage: "folder") { transferAction = .move(0) }
                                    .tint(.primary).foregroundStyle(.primary).disabled(
                                        selection.isEmpty
                                    ).accessibilityIdentifier("library.manage.move")
                            }
                            Button("移除", systemImage: "trash", role: .destructive) { confirmsRemoval = true }.disabled(
                                selection.isEmpty
                            ).accessibilityIdentifier("library.manage.remove")
                        }
                    }
                }
            }.toolbarBackground(.automatic, for: .bottomBar).toolbarVisibility(.visible, for: .bottomBar)
        }
    }
    private var selectableIDs: Set<String> { Set(entries.filter { ($0.aid ?? 0) > 0 }.map(\.id)) }
    private func clearSelectionState() {
        selection = []
        transferAction = nil
        confirmsRemoval = false
    }
    private func run(_ action: LibraryVideoManagementAction) {
        let selected = entries.filter { selection.contains($0.id) }
        Task {
            await controller.perform(entries: selected, source: source, action: action)
            selection = []
            await reload()
        }
    }
}

@MainActor private final class AccountLibraryRevisionObserver: ObservableObject {
    @Published private(set) var revision = 0
    private weak var boundStore: LibraryStore?
    private var boundPurpose: BiliAccountPurpose?
    private var cancellable: AnyCancellable?
    func bind(store: LibraryStore, purpose: BiliAccountPurpose) {
        guard boundStore !== store || boundPurpose != purpose else { return }
        boundStore = store
        boundPurpose = purpose
        let initial = store.accountLibraryRevision(for: purpose)
        if revision != initial { revision = initial }
        if purpose == .historyRead {
            cancellable = store.$accountWatchLaterChangeRevision.removeDuplicates().sink { [weak self] value in
                guard let self, self.revision != value else { return }
                self.revision = value
            }
        } else {
            cancellable = store.$accountFavoriteChangeRevision.removeDuplicates().sink { [weak self] value in
                guard let self, self.revision != value else { return }
                self.revision = value
            }
        }
    }
}

struct AccountLibraryListPage: View {
    let kind: AccountLibraryKind
    @ObservedObject var viewModel: MineViewModel
    @EnvironmentObject private var sessionStore: SessionStore
    @Environment(\.isRootTabContent) private var isRootTabContent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var titleState = FeedChromeTitleState()
    @StateObject private var libraryRevision = AccountLibraryRevisionObserver()
    @State private var selectedIDs = Set<String>()
    @State private var editMode: EditMode = .inactive
    @State private var confirmsClear = false
    @State private var searchText = ""
    @State private var sortOrder: LibraryVideoOrder = .original
    @State private var viewingFilter: WatchLaterViewingFilter = .all
    @State private var historyFilter: AccountHistoryFilter = .all
    @State private var rowActionNotice: SearchActionFeedbackNotice?
    var body: some View {
        let supportsNativeSearch = (kind == .history || kind == .watchLater) && sessionStore.isLoggedIn
        List(selection: managementEnabled ? $selectedIDs : nil) {
            if kind == .history && sessionStore.isLoggedIn && !items.isEmpty {
                historySections
            } else {
                Section {
                    content
                } header: {
                    if isSearching {
                        Text("仅搜索已加载的 \(items.count) 个内容").accessibilityIdentifier(
                            kind == .history ? "library.history.search.scope" : "library.watchLater.search.scope")
                    }
                    if kind == .watchLater, viewingFilter != .all {
                        Text("\(viewingFilter.title) · 已加载 \(items.count) 项，显示 \(visibleItems.count) 项")
                            .accessibilityIdentifier("library.watchLater.filter.scope")
                    } else if kind == .watchLater, !isSearching, sortOrder != .original {
                        Text("仅排序已加载的 \(items.count) 个内容").accessibilityIdentifier("library.watchLater.sort.scope")
                    }
                }
            }
        }.modifier(
            ConditionalSearchableModifier(
                isEnabled: supportsNativeSearch, text: $searchText,
                prompt: kind == .history ? "搜索观看记录" : "搜索已加载的稍后再看")
        ).modifier(
            AccountLibraryVideoManagementModifier(
                controller: viewModel.libraryManagement, enabled: managementEnabled, entries: visibleItems, source: nil,
                folders: viewModel.favoriteFolders, selection: $selectedIDs, editMode: $editMode, reload: reload,
                isRootTab: isRootTabContent)
        ).modifier(
            FavoriteFolderManagementModifier(
                viewModel: viewModel, controller: viewModel.libraryManagement,
                enabled: kind == .favorites && sessionStore.isLoggedIn)
        ).onChange(of: searchText) { _, _ in selectedIDs = [] }.onChange(of: sortOrder) { _, _ in selectedIDs = [] }
            .onChange(of: viewingFilter) { _, _ in selectedIDs = [] }
            .contentMargins(.top, isRootTabContent ? 0 : nil, for: .scrollContent)
            .formScrollsToTopOnRootTabReselection()
            .onScrollGeometryChange(for: AccountLibraryTitleScrollSample.self) { geometry in
                AccountLibraryTitleScrollSample(
                    sum: geometry.contentOffset.y + geometry.contentInsets.top, insetsTop: geometry.contentInsets.top)
            } action: { _, sample in
                if isRootTabContent {
                    titleState.update(
                        scrollSum: sample.sum, insetsTop: sample.insetsTop, tracksRefreshInsetInflation: false)
                }
            }
            .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: !isRootTabContent)
            .defersRemoteImageLoadsDuringFastScroll()
            .scrollDismissesKeyboard(.interactively).standardPageHorizontalContentMargins()
            .rootFloatingFeedTitle(
                kind.title, state: titleState, accessibilityID: "library.\(kind.accessibilityKey).title",
                isEnabled: isRootTabContent, hasAttachedTopSearchBar: supportsNativeSearch
            )
            .modifier(AccountLibraryNavigationChromeModifier(title: kind.title, isRootTabContent: isRootTabContent))
            .confirmationDialog(
                "清空稍后再看？", isPresented: $confirmsClear, titleVisibility: .visible
            ) {
                Button("清空全部", role: .destructive) {
                    Task {
                        _ = await viewModel.libraryManagement.mutate(purpose: .historyRead) { _ in
                            guard let displayed = viewModel.libraryManagement.displayedContexts[.historyRead] else {
                                throw CancellationError()
                            }
                            try await viewModel.libraryManagement.api.clearWatchLater(context: displayed)
                        }
                        selectedIDs = []
                        await reload()
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将移除该账号稍后再看中的全部视频，此操作不能撤销。")
            }.toolbar {
                if kind == .watchLater && sessionStore.isLoggedIn {
                    ToolbarItem(placement: .topBarTrailing) {
                        LibraryVideoSortMenu(order: $sortOrder, identifier: "library.watchLater.sort")
                    }
                }
                if managementEnabled {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Picker("观看状态", selection: $viewingFilter) {
                                ForEach(WatchLaterViewingFilter.allCases) { option in Text(option.title).tag(option) }
                            }.pickerStyle(.inline)
                            if let resume = visibleItems.first(where: { $0.resumeTime != nil }) ?? visibleItems.first {
                                VideoRouteLink(resume.videoItem) { Label("继续播放", systemImage: "play.fill") }
                            }
                            Button("清空稍后再看", systemImage: "trash", role: .destructive) { confirmsClear = true }
                                .disabled(items.isEmpty)
                        } label: {
                            Label("稍后再看操作", systemImage: "ellipsis.circle")
                        }.tint(.primary).foregroundStyle(.primary).accessibilityLabel("稍后再看操作")
                            .accessibilityIdentifier("library.watchLater.actions")
                            .accessibilityValue(viewingFilter.title).disabled(viewModel.libraryManagement.isBusy)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    AccountLibraryRefreshToolbarButton(
                        isLoggedIn: sessionStore.isLoggedIn, isLoading: state.isLoading, action: reload)
                }
            }.modifier(AccountLibraryToastOverlayModifier(notice: $rowActionNotice)).onAppear {
                libraryRevision.bind(
                    store: viewModel.libraryManagement.api.libraryStore,
                    purpose: kind == .watchLater ? .historyRead : .interaction)
            }.task(id: managedTaskID) {
                libraryRevision.bind(
                    store: viewModel.libraryManagement.api.libraryStore,
                    purpose: kind == .watchLater ? .historyRead : .interaction)
                if !selectedIDs.isEmpty { selectedIDs = [] }
                if editMode != .inactive { editMode = .inactive }
                if !searchText.isEmpty { searchText = "" }
                if sortOrder != .original { sortOrder = .original }
                if viewingFilter != .all { viewingFilter = .all }
                if historyFilter != .all { historyFilter = .all }
                guard !viewModel.libraryManagement.isBusy else { return }
                if sessionStore.isLoggedIn && items.isEmpty {
                    switch kind {
                    case .history: await viewModel.restoreHistorySnapshotIfAvailable()
                    case .watchLater: await viewModel.restoreWatchLaterSnapshotIfAvailable()
                    case .favorites: await viewModel.restoreFavoritesSnapshotIfAvailable()
                    }
                }
                await viewModel.synchronizeManagedLibrary(kind: kind)
                if kind == .history || state == .idle, sessionStore.isLoggedIn, !state.isLoading {
                    if kind == .history || items.isEmpty { await reload() }
                }
            }.refreshable { await reload() }
    }
    @ViewBuilder private var historySections: some View {
        let snapshot = viewModel.historySectionSnapshot(
            filter: historyFilter, query: normalizedSearch, timestampTitle: kind.timestampTitle)
        let filteredCount = snapshot.visibleCount
        let isAutoLoadPaused = viewModel.isHistoryAutoLoadPaused(filter: historyFilter, query: normalizedSearch)
        Section {
            Picker(
                "记录分类",
                selection: Binding(
                    get: { historyFilter },
                    set: { next in
                        Haptics.light()
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                            historyFilter = next
                        }
                    })
            ) {
                ForEach(AccountHistoryFilter.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("library.history.filter")
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        } footer: {
            if isSearching {
                Text("仅搜索已加载的 \(items.count) 个内容 · 显示 \(filteredCount) 项")
                    .accessibilityIdentifier("library.history.search.scope")
            } else if historyFilter != .all {
                Text("\(historyFilter.title) · 已加载 \(items.count) 项，显示 \(filteredCount) 项")
                    .accessibilityIdentifier("library.history.filter.scope")
            }
        }
        if snapshot.sections.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    LibraryEmptyRow(
                        title: isSearching ? "已加载的观看记录中没有匹配结果" : historyFilter.emptyTitle,
                        systemImage: "magnifyingglass")
                    HStack(spacing: 10) {
                        Button(isSearching ? "清除搜索" : "显示全部") {
                            Haptics.light()
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                                if isSearching { searchText = "" }
                                historyFilter = .all
                            }
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(.primary)
                        if !isSearching && viewModel.historyHasMore && !loadMoreState.isLoading {
                            Button("加载更早记录") {
                                Haptics.light()
                                viewModel.requestHistoryLoadMore(
                                    filter: historyFilter, query: normalizedSearch, manual: true)
                            }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .tint(.primary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        } else {
            ForEach(snapshot.sections) { section in
                Section(section.bucket.title) {
                    ForEach(section.rows) { row in
                        historyRow(row)
                    }
                }
            }
        }
        let refreshErrorMessage: String? = {
            if case .failed(let message) = state { return message }
            return nil
        }()
        let hasLoadMoreFailure: Bool = {
            if case .failed = loadMoreState { return true }
            return false
        }()
        if loadMoreState.isLoading || refreshErrorMessage != nil || hasLoadMoreFailure
            || (filteredCount > 0 && viewModel.historyHasMore)
        {
            Section {
                HistoryLoadMoreFooterRow(
                    loadMoreState: loadMoreState,
                    refreshErrorMessage: refreshErrorMessage,
                    hasMore: viewModel.historyHasMore,
                    isAutoLoadPausedForFilter: isAutoLoadPaused,
                    isFilteringOrSearching: snapshot.isFilteringOrSearching,
                    loadMoreTitle: kind.loadMoreTitle,
                    loadMoreErrorTitle: kind.loadMoreErrorTitle,
                    refreshErrorTitle: kind.errorTitle,
                    onRetryRefresh: { Task { await reload() } },
                    onTriggerLoadMore: { manual in
                        viewModel.requestHistoryLoadMore(
                            filter: historyFilter, query: normalizedSearch, manual: manual)
                    })
            }
        }
    }
    private func historyRow(_ row: AccountHistoryPreparedRow) -> some View {
        let item = row.entry
        let canDelete =
            sessionStore.isLoggedIn && row.canDeleteBase && !viewModel.deletingHistoryIDs.contains(item.id)
        return AccountLibraryManagedVideoRow(
            item: item, timestampTitle: kind.timestampTitle, isEditing: false,
            canManage: canDelete,
            isHistoryList: true,
            removalActionTitle: "删除",
            formattedTimestampOverride: row.formattedTimestamp,
            onActionFeedback: { isSuccess, message in
                withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
                    rowActionNotice = SearchActionFeedbackNotice(isSuccess: isSuccess, message: message)
                }
            }
        ) {
            Task {
                let result = await viewModel.deleteHistoryEntry(item)
                switch result {
                case .success:
                    Haptics.success()
                    AccessibilityNotification.Announcement("已从观看记录删除").post()
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
                        rowActionNotice = SearchActionFeedbackNotice(isSuccess: true, message: "已从观看记录删除")
                    }
                case .failure(let error):
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
                        rowActionNotice = SearchActionFeedbackNotice(isSuccess: false, message: error.localizedDescription)
                    }
                }
            }
        }.onAppear {
            viewModel.requestHistoryPrefetchIfNeeded(
                currentID: item.id, filter: historyFilter, query: normalizedSearch,
                timestampTitle: kind.timestampTitle)
        }
    }
    @ViewBuilder private var content: some View {
        if !sessionStore.isLoggedIn {
            EmptyStateView(title: kind.loggedOutTitle, systemImage: kind.systemImage, message: "登录账号后即可自动同步与管理。")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .listRowBackground(Color.clear)
        } else if items.isEmpty && state.isLoading {
            LibraryLoadingRow(title: kind.loadingTitle)
        } else if items.isEmpty, case .failed(let message) = state {
            LibraryErrorRow(title: kind.errorTitle, message: message) { Task { await reload() } }
        } else if kind == .favorites {
            FavoriteFolderManagementContent(viewModel: viewModel, controller: viewModel.libraryManagement)
        } else if items.isEmpty {
            EmptyStateView(title: kind.emptyTitle, systemImage: kind.systemImage, message: "下拉刷新或去浏览感兴趣的视频。")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .listRowBackground(Color.clear)
        } else {
            if kind == .watchLater, visibleItems.isEmpty {
                LibraryEmptyRow(
                    title: isSearching ? "已加载的稍后再看中没有匹配结果" : viewingFilter.emptyTitle, systemImage: "magnifyingglass")
            }
            ForEach(visibleItems) { item in
                AccountLibraryManagedVideoRow(
                    item: item, timestampTitle: kind.timestampTitle, isEditing: managementEnabled && editMode.isEditing,
                    canManage: managementEnabled && (item.aid ?? 0) > 0,
                    isWatchLaterList: kind == .watchLater,
                    onActionFeedback: { isSuccess, message in
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
                            rowActionNotice = SearchActionFeedbackNotice(isSuccess: isSuccess, message: message)
                        }
                    }
                ) {
                    Task {
                        await viewModel.libraryManagement.perform(entries: [item], source: nil, action: .remove)
                        await reload()
                    }
                }.onAppear {
                    if kind == .history {
                        viewModel.requestHistoryPrefetchIfNeeded(
                            currentID: item.id, filter: historyFilter, query: normalizedSearch,
                            timestampTitle: kind.timestampTitle)
                    }
                }
            }
            if items.isEmpty && state.isLoading {
                LibraryLoadingRow(title: kind.loadingTitle)
            } else if loadMoreState.isLoading {
                LibraryLoadingRow(title: kind.loadMoreTitle)
            } else if case .failed(let message) = state {
                LibraryErrorRow(title: kind.errorTitle, message: message) { Task { await reload() } }
            } else if case .failed(let message) = loadMoreState {
                LibraryErrorRow(title: kind.loadMoreErrorTitle, message: message) {
                    Task { if kind == .history { await viewModel.loadMoreHistory() } }
                }
            } else if kind == .history && viewModel.historyHasMore {
                LibraryLoadMoreTriggerRow(title: kind.loadMoreTitle) { Task { await viewModel.loadMoreHistory() } }
            }
        }
    }
    private var managementEnabled: Bool { sessionStore.isLoggedIn && kind == .watchLater }
    private var managedTaskID: String {
        "\(sessionStore.accountConfigurationVersion)-\(sessionStore.interactionAccountCredentialVersion)-\(sessionStore.historyAccountCredentialVersion)-\(sessionStore.playbackCredentialVersion)-\(libraryRevision.revision)"
    }
    private var items: [AccountVideoEntry] {
        switch kind {
        case .history: viewModel.accountHistory
        case .favorites: viewModel.accountFavorites
        case .watchLater: viewModel.accountWatchLater
        }
    }
    private var normalizedSearch: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isSearching: Bool { (kind == .watchLater || kind == .history) && !normalizedSearch.isEmpty }
    private var visibleItems: [AccountVideoEntry] {
        switch kind {
        case .watchLater: sortOrder.arrange(items.filter { viewingFilter.includes($0) }, query: normalizedSearch)
        case .history:
            AccountHistoryPresentationPolicy.filterAndSearch(
                entries: items, filter: historyFilter, query: normalizedSearch)
        case .favorites: items
        }
    }
    private var state: LoadingState {
        switch kind {
        case .history: viewModel.historyState
        case .favorites: viewModel.favoriteState
        case .watchLater: viewModel.watchLaterState
        }
    }
    private var loadMoreState: LoadingState { kind == .history ? viewModel.historyLoadMoreState : .idle }
    private func reload() async {
        guard !viewModel.libraryManagement.isBusy else { return }
        switch kind {
        case .history: await viewModel.refreshHistory()
        case .favorites: await viewModel.refreshFavorites()
        case .watchLater: await viewModel.refreshWatchLater()
        }
    }
}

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

private struct FavoriteFolderLoadMoreFooterRow: View {
    let loadMoreState: LoadingState
    let refreshErrorMessage: String?
    let hasMore: Bool
    let usesLocalArrangement: Bool
    let isSearching: Bool
    let onRetryRefresh: () -> Void
    let onLoadMore: () -> Void

    var body: some View {
        Group {
            if loadMoreState.isLoading {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在加载更多收藏").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
            } else if let refreshErrorMessage {
                LibraryErrorRow(title: "收藏夹同步失败", message: refreshErrorMessage, retry: onRetryRefresh)
            } else if case .failed(let message) = loadMoreState {
                LibraryErrorRow(title: "更多收藏加载失败", message: message, retry: onLoadMore)
            } else if hasMore {
                if usesLocalArrangement {
                    Button {
                        Haptics.light()
                        onLoadMore()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.down.circle")
                            Text(isSearching ? "加载更多收藏后继续搜索" : "加载更多收藏后继续排序")
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(
                        isSearching ? "library.favorite.search.loadMore" : "library.favorite.sort.loadMore")
                } else {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在加载更多收藏").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
                    .onAppear(perform: onLoadMore)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
    }
}

struct FavoriteFolderContentPage: View {
    let folder: FavoriteFolder
    @ObservedObject var viewModel: MineViewModel
    @EnvironmentObject private var sessionStore: SessionStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var libraryRevision = AccountLibraryRevisionObserver()
    @State private var selectedIDs = Set<String>()
    @State private var editMode: EditMode = .inactive
    @State private var searchText = ""
    @State private var sortOrder: LibraryVideoOrder = .original
    @State private var rowActionNotice: SearchActionFeedbackNotice?
    var body: some View {
        let snapshot = viewModel.favoriteFolderSnapshot(
            folderID: folder.id, sortOrder: sortOrder, query: normalizedSearch)
        let arrangedItems = snapshot.entries
        List(selection: managementEnabled ? $selectedIDs : nil) {
            Section {
                content(arrangedItems, snapshot: snapshot)
            } header: {
                if isSearching {
                    Text("仅搜索已加载的 \(items.count) 个内容").accessibilityIdentifier("library.favorite.search.scope")
                } else if sortOrder != .original {
                    Text("仅排序已加载的 \(items.count) 个内容").accessibilityIdentifier("library.favorite.sort.scope")
                } else if let count = viewModel.favoriteFolders.first(where: { $0.id == folder.id })?.mediaCount
                    ?? folder.mediaCount
                {
                    Text("\(count) 个内容")
                }
            }
        }.modifier(
            ConditionalSearchableModifier(
                isEnabled: sessionStore.isLoggedIn, text: $searchText, prompt: "搜索已加载的收藏")
        ).modifier(
            AccountLibraryVideoManagementModifier(
                controller: viewModel.libraryManagement, enabled: managementEnabled, entries: arrangedItems,
                source: folder, folders: viewModel.favoriteFolders, selection: $selectedIDs, editMode: $editMode,
                reload: reload)
        ).onChange(of: searchText) { _, _ in if !selectedIDs.isEmpty { selectedIDs = [] } }
            .onChange(of: sortOrder) { _, _ in if !selectedIDs.isEmpty { selectedIDs = [] } }
            .nativeTopScrollEdgeEffect().defersRemoteImageLoadsDuringFastScroll()
            .standardPageHorizontalContentMargins().visibleInlineNavigationTitle(
                {
                    let trimmed = folder.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    return trimmed.isEmpty ? "收藏夹" : trimmed
                }()
            ).toolbar {
                if sessionStore.isLoggedIn {
                    ToolbarItem(placement: .topBarTrailing) {
                        LibraryVideoSortMenu(order: $sortOrder, identifier: "library.favorite.sort")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    AccountLibraryRefreshToolbarButton(
                        isLoggedIn: sessionStore.isLoggedIn, isLoading: state.isLoading, action: reload)
                }
            }.modifier(AccountLibraryToastOverlayModifier(notice: $rowActionNotice)).onAppear {
                libraryRevision.bind(store: viewModel.libraryManagement.api.libraryStore, purpose: .interaction)
            }.task(id: managedTaskID) {
                libraryRevision.bind(store: viewModel.libraryManagement.api.libraryStore, purpose: .interaction)
                if !selectedIDs.isEmpty { selectedIDs = [] }
                if editMode != .inactive { editMode = .inactive }
                if !searchText.isEmpty { searchText = "" }
                if sortOrder != .original { sortOrder = .original }
                guard !viewModel.libraryManagement.isBusy else { return }
                if sessionStore.isLoggedIn && items.isEmpty {
                    await viewModel.restoreFavoriteFolderSnapshotIfAvailable(folder)
                }
                await viewModel.synchronizeManagedLibrary(kind: .favorites, folder: folder)
                if state == .idle, sessionStore.isLoggedIn, items.isEmpty, !state.isLoading { await reload() }
            }.refreshable { await reload() }
    }
    @ViewBuilder private func content(
        _ arrangedItems: [AccountVideoEntry], snapshot: FavoriteFolderContentSnapshot
    ) -> some View {
        if !sessionStore.isLoggedIn {
            LibraryEmptyRow(title: "登录后同步账号收藏", systemImage: "star")
        } else if items.isEmpty && state.isLoading {
            LibraryLoadingRow(title: "正在同步收藏夹")
        } else if items.isEmpty, case .failed(let message) = state {
            LibraryErrorRow(title: "收藏夹同步失败", message: message) { Task { await reload() } }
        } else if items.isEmpty {
            EmptyStateView(title: "这个收藏夹还没有视频", systemImage: "folder", message: "收藏喜欢的视频后会显示在这里。")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .listRowBackground(Color.clear)
        } else {
            if isSearching && arrangedItems.isEmpty {
                LibraryEmptyRow(title: "已加载的收藏中没有匹配结果", systemImage: "magnifyingglass")
            }
            ForEach(arrangedItems) { item in
                AccountLibraryManagedVideoRow(
                    item: item, timestampTitle: "收藏时间", isEditing: managementEnabled && editMode.isEditing,
                    canManage: managementEnabled && (item.aid ?? 0) > 0,
                    isWatchLaterList: false,
                    onActionFeedback: { isSuccess, message in
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
                            rowActionNotice = SearchActionFeedbackNotice(isSuccess: isSuccess, message: message)
                        }
                    }
                ) {
                    Task {
                        await viewModel.libraryManagement.perform(entries: [item], source: folder, action: .remove)
                        await reload()
                    }
                }.onAppear {
                    if !snapshot.usesLocalArrangement {
                        viewModel.requestFavoriteFolderPrefetchIfNeeded(
                            folder: folder, currentID: item.id, sortOrder: sortOrder, query: normalizedSearch)
                    }
                }
            }
            let loadMoreState = viewModel.favoriteFolderLoadMoreStates[folder.id] ?? .idle
            let refreshErrorMessage: String? = {
                if case .failed(let message) = state { return message }
                return nil
            }()
            let hasLoadMoreFailure: Bool = {
                if case .failed = loadMoreState { return true }
                return false
            }()
            if loadMoreState.isLoading || refreshErrorMessage != nil || hasLoadMoreFailure
                || viewModel.favoriteFolderHasMore[folder.id] == true
            {
                FavoriteFolderLoadMoreFooterRow(
                    loadMoreState: loadMoreState,
                    refreshErrorMessage: refreshErrorMessage,
                    hasMore: viewModel.favoriteFolderHasMore[folder.id] == true,
                    usesLocalArrangement: snapshot.usesLocalArrangement,
                    isSearching: isSearching,
                    onRetryRefresh: { Task { await reload() } },
                    onLoadMore: { viewModel.requestFavoriteFolderLoadMore(folder) })
            }
        }
    }
    private var managementEnabled: Bool {
        sessionStore.isLoggedIn
            && folder.canManage(
                accountMID: viewModel.libraryManagement.api.requestSnapshot(purpose: .interaction).currentUserMID)
    }
    private var managedTaskID: String {
        "\(sessionStore.accountConfigurationVersion)-\(sessionStore.interactionAccountCredentialVersion)-\(sessionStore.historyAccountCredentialVersion)-\(sessionStore.playbackCredentialVersion)-\(libraryRevision.revision)"
    }
    private var items: [AccountVideoEntry] { viewModel.favoriteFolderEntries[folder.id] ?? [] }
    private var normalizedSearch: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isSearching: Bool { !normalizedSearch.isEmpty }
    private var usesLocalArrangement: Bool { isSearching || sortOrder != .original }
    private var visibleItems: [AccountVideoEntry] { sortOrder.arrange(items, query: normalizedSearch) }
    private var state: LoadingState { viewModel.favoriteFolderEntryStates[folder.id] ?? .idle }
    private func reload() async {
        guard !viewModel.libraryManagement.isBusy else { return }
        await viewModel.refreshFavoriteFolder(folder)
    }
}

struct FavoriteFolderManagementContent: View {
    @ObservedObject var viewModel: MineViewModel
    @ObservedObject var controller: AccountLibraryManagementController
    @Environment(\.favoriteFolderManagementActions) private var actions
    private var accountMID: Int? { controller.api.requestSnapshot(purpose: .interaction).currentUserMID }
    var body: some View {
        Group {
            if viewModel.favoriteFolders.isEmpty { LibraryEmptyRow(title: "还没有收藏夹", systemImage: "folder") }
            ForEach(viewModel.favoriteFolders) { folder in
                let editable = folder.canManage(accountMID: accountMID) && !folder.isDefaultFolder
                NavigationLink(value: FavoriteFolderRoute(folder: folder)) {
                    FavoriteFolderRow(folder: folder, showsStatus: true, showsDisclosureIndicator: false)
                }.contextMenu {
                    if editable {
                        Button("编辑收藏夹", systemImage: "pencil") { actions?.edit(folder) }
                        Button("删除收藏夹", systemImage: "trash", role: .destructive) { actions?.delete(folder) }
                    }
                }.swipeActions {
                    if editable {
                        Button("删除", role: .destructive) { actions?.delete(folder) }
                        Button("编辑") { actions?.edit(folder) }
                    }
                }
            }
        }.disabled(controller.isBusy)
    }
}

private struct FavoriteFolderManagementActions {
    let edit: (FavoriteFolder?) -> Void
    let delete: (FavoriteFolder) -> Void
}

extension EnvironmentValues {
    @Entry fileprivate var favoriteFolderManagementActions: FavoriteFolderManagementActions? = nil
}

struct FavoriteFolderManagementModifier: ViewModifier {
    @ObservedObject var viewModel: MineViewModel
    @ObservedObject var controller: AccountLibraryManagementController
    @EnvironmentObject private var sessionStore: SessionStore
    let enabled: Bool
    @State private var editorFolder: FavoriteFolder?
    @State private var showsEditor = false
    @State private var showsSort = false
    @State private var pendingDeletion: FavoriteFolder?
    private var accountMID: Int? { controller.api.requestSnapshot(purpose: .interaction).currentUserMID }
    func body(content: Content) -> some View {
        let showsBlockingAlert =
            enabled && controller.message != nil
            && AccountLibraryFeedbackPolicy.usesBlockingAlert(isError: controller.lastMessageIsError, retryCount: 0)
        let showsToast = enabled && !showsBlockingAlert && controller.message != nil
        return content.environment(
            \.favoriteFolderManagementActions,
            enabled
                ? FavoriteFolderManagementActions(
                    edit: {
                        editorFolder = $0
                        showsEditor = true
                    }, delete: { pendingDeletion = $0 }) : nil
        ).overlay(alignment: .bottom) {
            if showsToast, let text = controller.message {
                AccountLibraryToastBanner(message: text) { controller.message = nil }
            }
        }.toolbar {
            if enabled {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("创建收藏夹", systemImage: "folder.badge.plus") {
                            editorFolder = nil
                            showsEditor = true
                        }
                        Button("收藏夹排序", systemImage: "arrow.up.arrow.down") { showsSort = true }.disabled(
                            viewModel.favoriteFolders.count < 2
                                || !viewModel.favoriteFolders.allSatisfy { $0.canManage(accountMID: accountMID) })
                    } label: {
                        Label("收藏夹管理", systemImage: "ellipsis.circle")
                    }.tint(.primary).foregroundStyle(.primary).accessibilityLabel("收藏夹管理")
                        .accessibilityIdentifier("library.favorites.actions").disabled(controller.isBusy)
                }
            }
        }.sheet(isPresented: $showsEditor) {
            FavoriteFolderEditor(folder: editorFolder, controller: controller) { await viewModel.refreshFavorites() }
                .softTopScrollEdgeContainer()
        }.sheet(isPresented: $showsSort) {
            FavoriteFolderSortSheet(folders: viewModel.favoriteFolders, controller: controller) {
                await viewModel.refreshFavorites()
            }.softTopScrollEdgeContainer()
        }.confirmationDialog(
            "删除「\(pendingDeletion?.displayTitle ?? "")」？",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除收藏夹", role: .destructive) {
                guard let folder = pendingDeletion else { return }
                pendingDeletion = nil
                Task {
                    _ = await controller.mutate(purpose: .interaction) { context in
                        try await controller.api.deleteFavoriteFolder(folder, context: context)
                    }
                    await viewModel.refreshFavorites()
                    viewModel.favoriteFolderEntries[folder.id] = nil
                    viewModel.favoriteFolderEntryStates[folder.id] = nil
                }
            }
            Button("取消", role: .cancel) { pendingDeletion = nil }
        } message: {
            Text("该收藏夹中的收藏关系将被移除，此操作不能撤销。其他收藏夹不受影响。")
        }.alert(
            "管理结果",
            isPresented: Binding(
                get: { showsBlockingAlert },
                set: { if !$0 { Task { @MainActor in controller.message = nil } } })
        ) {
            Button("好") { controller.message = nil }
        } message: {
            Text(controller.message ?? "")
        }.onChange(of: enabled) { _, value in if !value { resetPresentation() } }.onChange(
            of: sessionStore.interactionAccountCredentialVersion
        ) { _, _ in resetPresentation() }
    }
    private func resetPresentation() {
        showsEditor = false
        showsSort = false
        editorFolder = nil
        pendingDeletion = nil
    }
}

private struct FavoriteFolderEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @EnvironmentObject private var sessionStore: SessionStore
    let folder: FavoriteFolder?
    @ObservedObject var controller: AccountLibraryManagementController
    let reload: () async -> Void
    @State private var title = ""
    @State private var intro = ""
    @State private var isPrivate = false
    @State private var loadedFolder: FavoriteFolder?
    @State private var loading = true
    @State private var error: String?
    @State private var accountContext: LibraryManagementContext?
    private var canSave: Bool {
        FavoriteFolderEditorPolicy.canSave(
            isEditingExisting: folder != nil,
            title: title,
            intro: intro,
            isPrivate: isPrivate,
            originalTitle: loadedFolder?.displayTitle,
            originalIntro: loadedFolder?.intro,
            originalIsPrivate: loadedFolder?.isPrivateFolder,
            isLoading: loading,
            isBusy: controller.isBusy,
            hasContext: accountContext != nil)
    }
    var body: some View {
        NavigationStack {
            Form {
                if loading {
                    Section { ProgressView("正在读取收藏夹") }
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }
                Section("基本信息") {
                    TextField("名称", text: $title)
                    TextField("简介", text: $intro, axis: .vertical).lineLimit(3...6)
                }
                Section {
                    Toggle("私密收藏夹", isOn: $isPrivate).tint(appTintColor)
                } footer: {
                    Text("设为私密后，仅自己可见该收藏夹及其中的视频。")
                }
            }.appNativeSheetRootChrome(title: folder == nil ? "创建收藏夹" : "编辑收藏夹") {
                dismiss()
            } trailing: {
                Button {
                    Task {
                        guard let accountContext else { return }
                        let ok = await controller.mutate(purpose: .interaction) { _ in
                            try await controller.api.saveFavoriteFolder(
                                folder: loadedFolder, title: title, intro: intro, isPrivate: isPrivate,
                                context: accountContext)
                        }
                        if ok {
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            await reload()
                            dismiss()
                        } else {
                            error = controller.message
                            controller.message = nil
                        }
                    }
                } label: {
                    if controller.isBusy { ProgressView().controlSize(.small) } else { Text("保存") }
                }
                .fontWeight(.semibold)
                .buttonStyle(.borderedProminent)
                .tint(appTintFillColor)
                .disabled(!canSave)
            }.task {
                do {
                    let context = try await controller.api.libraryManagementContext(purpose: .interaction)
                    accountContext = context
                    if let folder {
                        loadedFolder = try await controller.api.fetchManagedFavoriteFolder(
                            id: folder.id, context: context)
                        guard let loadedFolder, loadedFolder.canManage(accountMID: context.snapshot.currentUserMID),
                            !loadedFolder.isDefaultFolder
                        else { throw BiliAPIError.api(code: -400, message: "该收藏夹不支持编辑") }
                        title = loadedFolder.displayTitle
                        intro = loadedFolder.intro ?? ""
                        isPrivate = loadedFolder.isPrivateFolder
                    }
                } catch {
                    self.error = error.localizedDescription
                    accountContext = nil
                }
                loading = false
            }
        }.onChange(of: error) { _, newValue in
            if let newValue {
                AccessibilityNotification.Announcement(newValue).post()
            }
        }.appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
            .interactiveDismissDisabled(controller.isBusy)
            .onChange(of: sessionStore.interactionAccountCredentialVersion) {
            _, _ in dismiss()
        }
    }
}

private struct FavoriteFolderSortSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @EnvironmentObject private var sessionStore: SessionStore
    let folders: [FavoriteFolder]
    @ObservedObject var controller: AccountLibraryManagementController
    let reload: () async -> Void
    @State private var ordered: [FavoriteFolder] = []
    @State private var context: LibraryManagementContext?
    @State private var error: String?
    private var canSave: Bool {
        FavoriteFolderSortPolicy.canSave(
            originalIDs: folders.map(\.id),
            orderedIDs: ordered.map(\.id),
            isBusy: controller.isBusy,
            hasContext: context != nil)
    }
    var body: some View {
        NavigationStack {
            List {
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }
                ForEach(ordered) { folder in
                    FavoriteFolderRow(folder: folder, showsStatus: true, showsDisclosureIndicator: false)
                        .moveDisabled(folder.isDefaultFolder)
                }.onMove { indices, destination in
                    var next = ordered
                    next.move(fromOffsets: indices, toOffset: destination)
                    guard
                        ordered.enumerated().filter({ $0.element.isDefaultFolder }).allSatisfy({
                            next[$0.offset].id == $0.element.id
                        })
                    else { return }
                    ordered = next
                }
            }.environment(\.editMode, .constant(.active)).disabled(controller.isBusy)
                .appNativeSheetRootChrome(title: "收藏夹排序") {
                    dismiss()
                } trailing: {
                    Button {
                        Task {
                            guard let context else { return }
                            let ok = await controller.mutate(purpose: .interaction) { _ in
                                try await controller.api.sortFavoriteFolders(ids: ordered.map(\.id), context: context)
                            }
                            if ok {
                                UINotificationFeedbackGenerator().notificationOccurred(.success)
                                await reload()
                                dismiss()
                            } else {
                                error = controller.message
                                controller.message = nil
                            }
                        }
                    } label: {
                        if controller.isBusy { ProgressView().controlSize(.small) } else { Text("保存") }
                    }
                    .fontWeight(.semibold)
                    .buttonStyle(.borderedProminent)
                    .tint(appTintFillColor)
                    .disabled(!canSave)
                }.task {
                ordered = folders
                do { context = try await controller.api.libraryManagementContext(purpose: .interaction) } catch {
                    self.error = error.localizedDescription
                }
            }
        }.onChange(of: error) { _, newValue in
            if let newValue {
                AccessibilityNotification.Announcement(newValue).post()
            }
        }.appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
            .interactiveDismissDisabled(controller.isBusy)
            .onChange(of: sessionStore.interactionAccountCredentialVersion) {
            _, _ in dismiss()
        }
    }
}
