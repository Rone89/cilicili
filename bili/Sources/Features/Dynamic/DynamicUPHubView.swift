import Combine
import SwiftUI
import UIKit

// MARK: - Layout & Partition Policy

nonisolated struct DynamicUPHubSections: Equatable {
    let live: [DynamicTopUploaderStripItem]
    let updated: [DynamicTopUploaderStripItem]
    let others: [DynamicTopUploaderStripItem]

    var isEmpty: Bool { live.isEmpty && updated.isEmpty && others.isEmpty }
    var firstPreferredOwner: VideoOwner? {
        live.first?.owner ?? updated.first?.owner ?? others.first?.owner
    }
    func item(forMID mid: Int) -> DynamicTopUploaderStripItem? {
        guard mid > 0 else { return nil }
        return live.first(where: { $0.owner.mid == mid })
            ?? updated.first(where: { $0.owner.mid == mid })
            ?? others.first(where: { $0.owner.mid == mid })
    }
}

nonisolated enum DynamicUPHubLayoutPolicy {
    static let splitSidebarWidth: CGFloat = 304
    static let splitMinimumContainerWidth: CGFloat = 900

    static func usesSplitTwoColumn(
        containerSize: CGSize,
        horizontalSizeClass: UserInterfaceSizeClass?,
        userInterfaceIdiom: UIUserInterfaceIdiom
    ) -> Bool {
        userInterfaceIdiom == .pad
            && horizontalSizeClass == .regular
            && containerSize.width >= splitMinimumContainerWidth
            && containerSize.width > containerSize.height
    }

    static func gridColumnCount(
        for containerWidth: CGFloat,
        horizontalSizeClass: UserInterfaceSizeClass?,
        isAccessibilitySize: Bool = false
    ) -> Int {
        if isAccessibilitySize {
            if containerWidth >= 860 { return 4 }
            if containerWidth >= 600 { return 3 }
            return 2
        }
        guard horizontalSizeClass == .regular || containerWidth >= 640 else { return 4 }
        if containerWidth >= 1050 { return 7 }
        if containerWidth >= 860 { return 6 }
        if containerWidth >= 640 { return 5 }
        return 4
    }

    static func defaultUpdatedPreviewCount(columnCount: Int) -> Int {
        columnCount >= 6 ? columnCount : columnCount * 2
    }

    static func honeycombRowPattern(
        for containerWidth: CGFloat,
        horizontalSizeClass: UserInterfaceSizeClass?,
        isAccessibilitySize: Bool = false
    ) -> (wide: Int, narrow: Int) {
        if isAccessibilitySize {
            if containerWidth >= 860 { return (4, 3) }
            return (3, 2)
        }
        guard horizontalSizeClass == .regular || containerWidth >= 640 else { return (4, 3) }
        if containerWidth >= 1050 { return (7, 6) }
        if containerWidth >= 860 { return (6, 5) }
        if containerWidth >= 640 { return (5, 4) }
        return (4, 3)
    }

    static func defaultHoneycombUpdatedPreviewCount(wideCount: Int, narrowCount: Int) -> Int {
        let safeWide = max(1, wideCount)
        let safeNarrow = max(1, narrowCount)
        return safeWide >= 5 ? (safeWide + safeNarrow) : (safeWide * 2 + safeNarrow)
    }

    static func honeycombRows<T>(from items: [T], wideCount: Int, narrowCount: Int) -> [[T]] {
        guard !items.isEmpty else { return [] }
        let safeWide = max(1, wideCount)
        let safeNarrow = max(1, narrowCount)
        var rows: [[T]] = []
        var index = 0
        var isWideRow = true
        while index < items.count {
            let count = isWideRow ? safeWide : safeNarrow
            let end = min(index + count, items.count)
            rows.append(Array(items[index..<end]))
            index = end
            isWideRow.toggle()
        }
        return rows
    }

    static func honeycombScrollTransitionScale(
        phaseValue: Double,
        reduceMotion: Bool
    ) -> CGFloat {
        guard !reduceMotion else { return 1 }
        let t = min(1, abs(phaseValue))
        return CGFloat(1.0 - 0.14 * t * t)
    }

    static func shouldAutoLoadMore(
        isLoading: Bool,
        hasMore: Bool,
        hasError: Bool,
        hasInitialPage: Bool
    ) -> Bool {
        !isLoading && hasMore && !hasError && hasInitialPage
    }

    static func shouldPrefetchMore(
        rowIndex: Int,
        totalRows: Int,
        thresholdFromEnd: Int = 2
    ) -> Bool {
        guard totalRows > 0, rowIndex >= 0 else { return false }
        return rowIndex >= max(0, totalRows - max(1, thresholdFromEnd))
    }

    static func partitionItems(
        portalItems: [DynamicTopUploaderStripItem],
        followedOwners: [VideoOwner],
        searchQuery: String,
        searchResults: [VideoOwner]
    ) -> DynamicUPHubSections {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return partitionSearchItems(
                portalItems: portalItems,
                followedOwners: followedOwners,
                keyword: trimmed,
                searchResults: searchResults)
        }
        var seenLive = Set<Int>()
        var seenUpdated = Set<Int>()
        var seenOthers = Set<Int>()
        var live: [DynamicTopUploaderStripItem] = []
        var updated: [DynamicTopUploaderStripItem] = []
        var others: [DynamicTopUploaderStripItem] = []

        for item in portalItems where item.owner.mid > 0 || item.liveRoom != nil {
            if item.liveRoom != nil {
                if item.owner.mid <= 0 || seenLive.insert(item.owner.mid).inserted {
                    live.append(item)
                }
            } else if item.hasUpdate {
                guard !seenLive.contains(item.owner.mid), seenUpdated.insert(item.owner.mid).inserted else { continue }
                updated.append(item)
            } else {
                guard !seenLive.contains(item.owner.mid), !seenUpdated.contains(item.owner.mid),
                    seenOthers.insert(item.owner.mid).inserted
                else { continue }
                others.append(item)
            }
        }
        for owner in followedOwners where owner.mid > 0 {
            guard !seenLive.contains(owner.mid), !seenUpdated.contains(owner.mid),
                seenOthers.insert(owner.mid).inserted
            else { continue }
            others.append(DynamicTopUploaderStripItem(owner: owner, liveRoom: nil, hasUpdate: false))
        }
        return DynamicUPHubSections(live: live, updated: updated, others: others)
    }

    private static func partitionSearchItems(
        portalItems: [DynamicTopUploaderStripItem],
        followedOwners: [VideoOwner],
        keyword: String,
        searchResults: [VideoOwner]
    ) -> DynamicUPHubSections {
        let needle = keyword.lowercased()
        var portalByMID: [Int: DynamicTopUploaderStripItem] = [:]
        for item in portalItems where item.owner.mid > 0 {
            if portalByMID[item.owner.mid] == nil { portalByMID[item.owner.mid] = item }
        }
        var seen = Set<Int>()
        var matched: [DynamicTopUploaderStripItem] = []

        func matches(_ owner: VideoOwner, roomTitle: String?) -> Bool {
            if owner.name.lowercased().contains(needle) { return true }
            if let roomTitle, roomTitle.lowercased().contains(needle) { return true }
            return false
        }

        for item in portalItems where item.owner.mid > 0 {
            guard matches(item.owner, roomTitle: item.liveRoom?.title),
                seen.insert(item.owner.mid).inserted
            else { continue }
            matched.append(item)
        }
        for owner in followedOwners where owner.mid > 0 {
            guard matches(owner, roomTitle: nil), seen.insert(owner.mid).inserted else { continue }
            matched.append(
                portalByMID[owner.mid]
                    ?? DynamicTopUploaderStripItem(owner: owner, liveRoom: nil, hasUpdate: false))
        }
        for owner in searchResults where owner.mid > 0 {
            guard seen.insert(owner.mid).inserted else { continue }
            matched.append(
                portalByMID[owner.mid]
                    ?? DynamicTopUploaderStripItem(owner: owner, liveRoom: nil, hasUpdate: false))
        }

        let live = matched.filter { $0.liveRoom != nil }
        let updated = matched.filter { $0.liveRoom == nil && $0.hasUpdate }
        let others = matched.filter { $0.liveRoom == nil && !$0.hasUpdate }
        return DynamicUPHubSections(live: live, updated: updated, others: others)
    }
}

private enum DynamicUPHubPalette {
    static func liveAccent(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 1.0, green: 91 / 255, blue: 138 / 255)
            : Color(red: 229 / 255, green: 57 / 255, blue: 107 / 255)
    }
    static func liveSoftBackground(for colorScheme: ColorScheme) -> Color {
        liveAccent(for: colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.11)
    }
    static func updateAccent(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 64 / 255, green: 156 / 255, blue: 1.0)
            : Color(red: 10 / 255, green: 122 / 255, blue: 1.0)
    }
    static func updateSoftBackground(for colorScheme: ColorScheme) -> Color {
        updateAccent(for: colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.10)
    }
}

nonisolated enum DynamicUPHubDisplayStyle: String, CaseIterable, Equatable {
    case honeycomb, grid, list

    var title: String {
        switch self {
        case .honeycomb: "蜂窝"
        case .grid: "网格"
        case .list: "列表"
        }
    }

    var systemImage: String {
        switch self {
        case .honeycomb: "circle.hexagongrid"
        case .grid: "square.grid.2x2"
        case .list: "list.bullet"
        }
    }
}

private enum DynamicUPAvatarRingStyle {
    case classic
    case honeycomb
}

private struct DynamicUPHoneycombRow: Identifiable {
    let id: String
    let items: [DynamicTopUploaderStripItem]
}

// MARK: - View Model

@MainActor final class DynamicUPHubModel: ObservableObject {
    @Published private(set) var portalItems: [DynamicTopUploaderStripItem] = [] {
        didSet { sectionsDirty = true }
    }
    @Published private(set) var isLoadingPortal = false
    @Published private(set) var portalErrorMessage: String?
    @Published private(set) var currentUserOwner: VideoOwner? {
        didSet { sectionsDirty = true }
    }
    @Published var searchText = "" {
        didSet {
            sectionsDirty = true
            selectionModel.updateSearchQuery(searchText)
        }
    }
    @Published private(set) var selectionModel: DynamicUPSelectionModel
    private let api: BiliAPIClient
    private var hasLoadedPortal = false
    private var cancellable: AnyCancellable?
    private var cachedSections = DynamicUPHubSections(live: [], updated: [], others: [])
    private var sectionsDirty = true

    init(api: BiliAPIClient) {
        self.api = api
        self.selectionModel = DynamicUPSelectionModel(api: api, recentOwners: [])
        bindSelectionModel()
    }

    private func bindSelectionModel() {
        cancellable = selectionModel.objectWillChange.sink { [weak self] _ in
            self?.sectionsDirty = true
            self?.objectWillChange.send()
        }
    }

    func resetForAccountChange() {
        searchText = ""
        resetForLoggedOut()
        selectionModel = DynamicUPSelectionModel(api: api, recentOwners: [])
        sectionsDirty = true
        bindSelectionModel()
    }

    var isSearching: Bool { !selectionModel.searchQuery.isEmpty }
    var sections: DynamicUPHubSections {
        if sectionsDirty {
            cachedSections = DynamicUPHubLayoutPolicy.partitionItems(
                portalItems: portalItems,
                followedOwners: selectionModel.owners.filter { $0.mid != currentUserOwner?.mid },
                searchQuery: selectionModel.searchQuery,
                searchResults: selectionModel.searchOwners)
            sectionsDirty = false
        }
        return cachedSections
    }

    func loadIfNeeded(isLoggedIn: Bool) async {
        guard isLoggedIn else {
            resetForLoggedOut()
            return
        }
        async let portalTask: Void = loadPortalIfNeeded()
        async let followingsTask: Void = selectionModel.loadInitial()
        _ = await (portalTask, followingsTask)
        await syncCurrentUserOwner()
    }

    func refresh(isLoggedIn: Bool) async {
        guard isLoggedIn else {
            resetForLoggedOut()
            return
        }
        await loadPortal(force: true)
    }

    func loadMore() async {
        if isSearching {
            await selectionModel.loadSearch()
        } else {
            await selectionModel.loadMore()
        }
    }

    var canAutoLoadMore: Bool {
        let loading = isSearching ? selectionModel.isSearching : selectionModel.isLoading
        let hasMore = isSearching ? selectionModel.searchHasMore : selectionModel.hasMore
        let hasError = (isSearching ? selectionModel.searchErrorMessage : selectionModel.errorMessage) != nil
        let hasInitialPage = isSearching ? !selectionModel.searchOwners.isEmpty : selectionModel.hasCompletedInitialLoad
        return DynamicUPHubLayoutPolicy.shouldAutoLoadMore(
            isLoading: loading,
            hasMore: hasMore,
            hasError: hasError,
            hasInitialPage: hasInitialPage)
    }

    func autoLoadMoreIfNeeded() async {
        guard canAutoLoadMore else { return }
        await loadMore()
    }

    func runDebouncedSearchIfNeeded() async {
        guard !selectionModel.searchQuery.isEmpty else { return }
        guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
        await selectionModel.loadSearch()
    }

    func clearSearch() {
        searchText = ""
    }

    private func loadPortalIfNeeded() async {
        guard !hasLoadedPortal, !isLoadingPortal else { return }
        await loadPortal(force: false)
    }

    private func loadPortal(force: Bool) async {
        guard force || !hasLoadedPortal else { return }
        isLoadingPortal = true
        portalErrorMessage = nil
        defer { isLoadingPortal = false }
        do {
            let portal = try await api.fetchDynamicPortal()
            try Task.checkCancellation()
            portalItems = DynamicFeedLifecycleCoordinator.makePortalUploaderItems(portal: portal, limit: nil)
            hasLoadedPortal = true
        } catch is CancellationError {
            return
        } catch {
            portalErrorMessage = error.localizedDescription
        }
    }

    private func syncCurrentUserOwner() async {
        let context = await api.dynamicFeedRequestContext()
        guard !Task.isCancelled else { return }
        if context.isLoggedIn, let mid = context.currentUserMID, mid > 0 {
            currentUserOwner = VideoOwner(mid: mid, name: "我", face: nil)
        } else {
            currentUserOwner = nil
        }
    }

    private func resetForLoggedOut() {
        portalItems = []
        isLoadingPortal = false
        portalErrorMessage = nil
        currentUserOwner = nil
        hasLoadedPortal = false
    }
}

// MARK: - Adaptive Container

struct DynamicUPHubContainer: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let api: BiliAPIClient
    @ObservedObject var hubModel: DynamicUPHubModel
    @ObservedObject var holder: DynamicViewModelHolder
    let isLoggedIn: Bool
    var accountRevision: Int = 0
    let layoutMode: DynamicFeedLayoutMode
    let usesSplitTwoColumn: Bool
    @Binding var selectedUP: VideoOwner?
    let onSelectUP: (VideoOwner) -> Void
    let onFilterByUP: (VideoOwner) -> Void
    let onClearSelectedUP: () -> Void
    let titleState: FeedChromeTitleState

    var body: some View {
        Group {
            if !isLoggedIn {
                ScrollView {
                    DynamicLoginEmptyState()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 96)
                }
                .modifier(DynamicAdaptiveBottomPadding(isRegularWidth: horizontalSizeClass == .regular))
                .background(Color(.systemGroupedBackground))
            } else if usesSplitTwoColumn {
                DynamicUPHubSplitView(
                    api: api, hubModel: hubModel, holder: holder,
                    isLoggedIn: isLoggedIn, layoutMode: layoutMode,
                    selectedUP: $selectedUP, onSelectUP: onSelectUP,
                    onFilterByUP: onFilterByUP, onClearSelectedUP: onClearSelectedUP,
                    titleState: titleState)
            } else {
                DynamicUPHubWorkbenchView(
                    hubModel: hubModel, isLoggedIn: isLoggedIn,
                    titleState: titleState,
                    onSelectUP: onSelectUP)
            }
        }
        .task(id: DynamicUPHubLoadKey(isLoggedIn: isLoggedIn, accountRevision: accountRevision)) {
            await hubModel.loadIfNeeded(isLoggedIn: isLoggedIn)
        }
        .task(id: hubModel.selectionModel.searchQuery) {
            await hubModel.runDebouncedSearchIfNeeded()
        }
    }
}

struct DynamicUPHubLoadKey: Hashable {
    let isLoggedIn: Bool
    let accountRevision: Int
}

// MARK: - Scheme C: iPad Landscape Two-Column Split

private struct DynamicUPHubSplitView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openLiveRoomAction) private var openLiveRoom
    @Environment(\.prewarmLiveRoomAction) private var prewarmLiveRoom
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    let api: BiliAPIClient
    @ObservedObject var hubModel: DynamicUPHubModel
    @ObservedObject var holder: DynamicViewModelHolder
    let isLoggedIn: Bool
    let layoutMode: DynamicFeedLayoutMode
    @Binding var selectedUP: VideoOwner?
    let onSelectUP: (VideoOwner) -> Void
    let onFilterByUP: (VideoOwner) -> Void
    let onClearSelectedUP: () -> Void
    let titleState: FeedChromeTitleState

    var body: some View {
        let sections = hubModel.sections
        HStack(spacing: 0) {
            sidebar(sections: sections)
                .frame(width: DynamicUPHubLayoutPolicy.splitSidebarWidth)
                .background(Color(.systemGroupedBackground))
            Divider()
            detailPane(sections: sections)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(layoutMode.usesMultiColumnFeed ? Color(.systemGroupedBackground) : Color(.systemBackground))
        }
        .overlay(alignment: .top) { Divider().opacity(0.6) }
        .onChange(of: sections.firstPreferredOwner?.mid) { _, _ in
            selectInitialUPIfNeeded(from: sections)
        }
        .onAppear {
            titleState.reset()
            selectInitialUPIfNeeded(from: sections)
        }
    }

    private func selectInitialUPIfNeeded(from sections: DynamicUPHubSections) {
        guard selectedUP == nil, !hubModel.isSearching, let first = sections.firstPreferredOwner else { return }
        onSelectUP(first)
    }

    private func sidebar(sections: DynamicUPHubSections) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                DynamicUPHubSearchField(text: $hubModel.searchText, placeholder: "搜索已关注的 UP 主")
                    .padding(.bottom, 6)
                if !hubModel.isSearching, let me = hubModel.currentUserOwner {
                    sidebarRow(
                        item: DynamicTopUploaderStripItem(owner: me, liveRoom: nil, hasUpdate: false),
                        isSelected: selectedUP?.mid == me.mid,
                        subtitleOverride: "查看我的动态")
                }
                if hubModel.isLoadingPortal && sections.isEmpty {
                    DynamicUPHubListSkeleton(rowCount: 8)
                } else if sections.isEmpty {
                    DynamicUPHubEmptyView(
                        isSearching: hubModel.isSearching,
                        searchQuery: hubModel.selectionModel.searchQuery,
                        onClearSearch: hubModel.clearSearch)
                    .padding(.top, 28)
                } else {
                    if !sections.live.isEmpty {
                        splitSectionHeader(title: "正在直播", count: sections.live.count, dotColor: DynamicUPHubPalette.liveAccent(for: colorScheme))
                        ForEach(sections.live) { item in
                            sidebarRow(item: item, isSelected: selectedUP?.mid == item.owner.mid)
                        }
                    }
                    if !sections.updated.isEmpty {
                        splitSectionHeader(title: "最近更新", count: sections.updated.count, dotColor: DynamicUPHubPalette.updateAccent(for: colorScheme))
                        ForEach(sections.updated) { item in
                            sidebarRow(item: item, isSelected: selectedUP?.mid == item.owner.mid)
                        }
                    }
                    if !sections.others.isEmpty {
                        splitSectionHeader(
                            title: hubModel.isSearching ? "匹配结果" : "全部关注",
                            count: sections.others.count,
                            dotColor: nil)
                        ForEach(sections.others) { item in
                            sidebarRow(item: item, isSelected: selectedUP?.mid == item.owner.mid)
                        }
                    }
                    DynamicUPHubPaginationFooter(hubModel: hubModel)
                        .padding(.top, 8)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
        }
        .modifier(DynamicAdaptiveBottomPadding(isRegularWidth: true))
        .scrollIndicators(.hidden)
        .refreshable { await hubModel.refresh(isLoggedIn: isLoggedIn) }
        .nativePullRefreshSensitivity()
    }

    private func splitSectionHeader(title: String, count: Int, dotColor: Color?) -> some View {
        HStack(spacing: 6) {
            if let dotColor {
                Circle().fill(dotColor).frame(width: 7, height: 7).accessibilityHidden(true)
            }
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("\(count)")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.top, 12)
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func sidebarRow(
        item: DynamicTopUploaderStripItem,
        isSelected: Bool,
        subtitleOverride: String? = nil
    ) -> some View {
        let subtitle: String =
            subtitleOverride
            ?? (item.liveRoom.flatMap { $0.title.isEmpty ? nil : $0.title })
            ?? (item.isLive ? "正在直播" : (item.hasUpdate ? "有新动态" : "常看关注"))
        let accessibilitySummary =
            item.isLive ? "\(item.owner.name)，正在直播：\(subtitle)"
            : (item.hasUpdate ? "\(item.owner.name)，有新动态" : item.owner.name)
        return Button {
            Haptics.light()
            onSelectUP(item.owner)
        } label: {
            HStack(spacing: 10) {
                DynamicUPAvatarBadge(item: item, diameter: 38, showsUpdateDot: true, showsClassicLivePill: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.owner.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(item.isLive ? DynamicUPHubPalette.liveAccent(for: colorScheme) : .secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let liveRoom = item.liveRoom {
                    DynamicUPLiveRoomPill(
                        liveRoom: liveRoom, label: "直播", compact: true,
                        onOpen: openLiveRoom?.closure, onPrewarm: prewarmLiveRoom?.closure)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(minHeight: 52)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Color(.secondarySystemGroupedBackground) : .clear)
            )
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color(.separator).opacity(0.28), lineWidth: 0.5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("dynamic.up.sidebar.\(item.owner.mid)")
        .contextMenu {
            DynamicUPContextMenuItems(
                item: item, onSelectUP: onSelectUP,
                onOpenLiveRoom: openLiveRoom?.closure, onOpenSpace: openVideoOwnerRoute?.closure)
        }
    }

    @ViewBuilder private func detailPane(sections: DynamicUPHubSections) -> some View {
        if let activeUP = selectedUP {
            let matchingPortalItem = sections.item(forMID: activeUP.mid)
            let headerItem =
                matchingPortalItem
                ?? DynamicTopUploaderStripItem(owner: activeUP, liveRoom: nil, hasUpdate: false)
            if let viewModel = holder.viewModel,
                viewModel.feedKind == .up,
                viewModel.query.hostMID == activeUP.mid
            {
                DynamicFeedScreenContent(
                    api: api, viewModel: viewModel,
                    topUploaderStripViewModel: holder.topUploaderStripViewModel ?? viewModel,
                    isLoggedIn: isLoggedIn, layoutMode: layoutMode,
                    selectedUP: activeUP, onChooseUP: nil,
                    onFilterByUP: onFilterByUP, onClearSelectedUP: onClearSelectedUP,
                    titleState: nil,
                    showsTopUploaderStrip: false,
                    showsSelectedUPBanner: false,
                    embeddedHeader: AnyView(
                        DynamicUPSelectedHeaderCard(
                            item: headerItem,
                            usesGroupedSurface: layoutMode.usesMultiColumnFeed)
                            .padding(.top, 2)
                            .padding(.bottom, 6)
                    ))
            } else {
                VStack(spacing: 0) {
                    DynamicUPSelectedHeaderCard(
                        item: headerItem,
                        usesGroupedSurface: layoutMode.usesMultiColumnFeed)
                        .padding(.horizontal, 20)
                        .padding(.top, 2)
                        .padding(.bottom, 6)
                    DynamicInitialFeedContent(isLoggedIn: isLoggedIn, layoutMode: layoutMode)
                }
            }
        } else {
            ContentUnavailableView {
                Label("选择 UP 主", systemImage: "person.crop.circle")
            } description: {
                Text("在左侧列表点选一位 UP 主，查看 TA 的动态。")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

nonisolated enum DynamicUPSelectedHeaderPolicy {
    /// On single-column white `systemBackground` feeds, use `secondarySystemBackground` (light gray) so the card
    /// visibly separates from the page; on multi-column `systemGroupedBackground` feeds, use `secondarySystemGroupedBackground`.
    static func usesGroupedCardSurface(usesMultiColumnFeed: Bool) -> Bool {
        usesMultiColumnFeed
    }

    /// Keeps the header card as a compact single row on standard widths; only stacks vertically at Accessibility
    /// Dynamic Type sizes or when a live button plus multiple trailing actions would crowd a compact width.
    static func stacksActionsVertically(
        isAccessibilitySize: Bool,
        isCompactWidth: Bool,
        hasLiveAction: Bool,
        trailingActionCount: Int
    ) -> Bool {
        if isAccessibilitySize { return true }
        return isCompactWidth && hasLiveAction && trailingActionCount >= 2
    }

    static func showsSpaceAffordance(ownerMID: Int, hasSpaceAction: Bool) -> Bool {
        ownerMID > 0 && hasSpaceAction
    }
}

struct DynamicUPSelectedHeaderCard: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.openLiveRoomAction) private var openLiveRoom
    @Environment(\.prewarmLiveRoomAction) private var prewarmLiveRoom
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    let item: DynamicTopUploaderStripItem
    var usesGroupedSurface: Bool = false
    var onReturnToUPList: (() -> Void)? = nil
    var onChangeUP: (() -> Void)? = nil
    var onClearFilter: (() -> Void)? = nil

    private var statusText: String {
        if let title = item.liveRoom?.title, !title.isEmpty { return "正在直播 · \(title)" }
        if item.isLive { return "正在直播" }
        if item.hasUpdate { return "最近有新动态" }
        return "TA 的动态"
    }

    private var trailingActionCount: Int {
        var count = 0
        if onReturnToUPList != nil { count += 1 }
        if onChangeUP != nil { count += 1 }
        if onClearFilter != nil { count += 1 }
        return count
    }

    private var stacksActions: Bool {
        DynamicUPSelectedHeaderPolicy.stacksActionsVertically(
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
            isCompactWidth: horizontalSizeClass == .compact,
            hasLiveAction: item.liveRoom != nil,
            trailingActionCount: trailingActionCount)
    }

    private var showsSpaceAffordance: Bool {
        DynamicUPSelectedHeaderPolicy.showsSpaceAffordance(
            ownerMID: item.owner.mid,
            hasSpaceAction: openVideoOwnerRoute != nil)
    }

    private var cardSurfaceColor: Color {
        DynamicUPSelectedHeaderPolicy.usesGroupedCardSurface(usesMultiColumnFeed: usesGroupedSurface)
            ? Color(.secondarySystemGroupedBackground)
            : Color(.secondarySystemBackground)
    }

    var body: some View {
        Group {
            if stacksActions {
                VStack(alignment: .leading, spacing: 8) {
                    identityBlock
                    actionPills
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .center, spacing: 10) {
                    identityBlock
                    Spacer(minLength: 6)
                    actionPills
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(cardSurfaceColor)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color(.separator).opacity(usesGroupedSurface ? 0.22 : 0.14), lineWidth: 0.5)
        }
    }

    @ViewBuilder private var identityBlock: some View {
        let content = HStack(spacing: 10) {
            DynamicUPAvatarBadge(
                item: item, diameter: stacksActions ? 40 : 36,
                showsUpdateDot: true, showsClassicLivePill: false)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(item.owner.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    if showsSpaceAffordance {
                        HStack(spacing: 1.5) {
                            Text("空间")
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    }
                }
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(item.isLive ? DynamicUPHubPalette.liveAccent(for: colorScheme) : .secondary)
                    .lineLimit(1)
            }
            .layoutPriority(1)
        }
        if item.owner.mid > 0, let openVideoOwnerRoute {
            Button {
                Haptics.light()
                openVideoOwnerRoute(item.owner)
            } label: {
                content
                    .frame(minHeight: 42, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.owner.name)，\(statusText)")
            .accessibilityHint("轻点进入个人空间")
            .accessibilityIdentifier("dynamic.up.openSpace")
        } else {
            content
        }
    }

    private var actionPills: some View {
        HStack(spacing: 6) {
            if let liveRoom = item.liveRoom {
                DynamicUPLiveRoomPill(
                    liveRoom: liveRoom,
                    label: stacksActions ? "直播间" : "看直播",
                    compact: !stacksActions,
                    onOpen: openLiveRoom?.closure,
                    onPrewarm: prewarmLiveRoom?.closure)
            }
            if stacksActions {
                Spacer(minLength: 8)
            }
            if let onReturnToUPList {
                Button {
                    Haptics.light()
                    onReturnToUPList()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.caption2.weight(.bold))
                            .accessibilityHidden(true)
                        Text("UP 列表")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 11)
                    .frame(minHeight: 32)
                    .background(Color(.tertiarySystemFill), in: Capsule())
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44)
                .fixedSize()
                .accessibilityLabel("返回 UP 主列表")
                .accessibilityIdentifier("dynamic.up.returnToList")
            }
            if let onChangeUP {
                Button {
                    Haptics.light()
                    onChangeUP()
                } label: {
                    HStack(spacing: 4) {
                        Text("更换")
                        Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).accessibilityHidden(true)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 11)
                    .frame(minHeight: 32)
                    .background(Color(.tertiarySystemFill), in: Capsule())
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44)
                .fixedSize()
                .accessibilityLabel("更换 UP 主")
                .accessibilityIdentifier("dynamic.up.change")
            }
            if let onClearFilter {
                Button {
                    Haptics.light()
                    onClearFilter()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "xmark").font(.caption2.weight(.bold)).accessibilityHidden(true)
                        Text("全部")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(softBadgeTextColor)
                    .padding(.horizontal, 11)
                    .frame(minHeight: 32)
                    .background(appTintColor.opacity(0.12), in: Capsule())
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44)
                .fixedSize()
                .accessibilityLabel("返回全部动态")
                .accessibilityIdentifier("dynamic.up.clearFilter")
            }
        }
    }
}

// MARK: - Scheme B: Sectioned Workbench (Portrait / Phone / Narrow Split View)

struct DynamicUPHubTitleScrollSample: Equatable {
    let sum, insetsTop: CGFloat
    static let zero = Self(sum: 0, insetsTop: 0)
    static func quantized(sum: CGFloat, insetsTop: CGFloat) -> Self {
        let clampedInsets = (insetsTop * 2).rounded() / 2
        let saturation = FeedChromeTitleState.fadeDistance + 4
        let clampedSum: CGFloat = sum > saturation ? saturation : (sum * 2).rounded() / 2
        return Self(sum: clampedSum, insetsTop: clampedInsets)
    }
}

private struct DynamicUPHubWorkbenchView: View {
    @AppStorage("cc.bili.dynamic.upHubDisplayStyle.v2") private var rawStyle = DynamicUPHubDisplayStyle.honeycomb.rawValue
    @AppStorage("cc.bili.dynamic.upHubHoneycombShowsLabels") private var honeycombShowsLabels = true
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoUnfoldedInnerDisplay
    @Environment(\.usesDuoVerticalBar) private var usesDuoVerticalBar
    @Environment(\.openLiveRoomAction) private var openLiveRoom
    @Environment(\.prewarmLiveRoomAction) private var prewarmLiveRoom
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @ObservedObject var hubModel: DynamicUPHubModel
    let isLoggedIn: Bool
    var titleState: FeedChromeTitleState? = nil
    let onSelectUP: (VideoOwner) -> Void
    @State private var expandsUpdated = false

    private var avoidsDuoCoverTrailingButton: Bool {
        usesDuoVerticalBar && !isDuoUnfoldedInnerDisplay
    }

    private var displayStyle: DynamicUPHubDisplayStyle {
        DynamicUPHubDisplayStyle(rawValue: rawStyle) ?? .honeycomb
    }

    private var styleBinding: Binding<DynamicUPHubDisplayStyle> {
        Binding(
            get: { displayStyle },
            set: { newValue in
                guard rawStyle != newValue.rawValue else { return }
                Haptics.light()
                withAnimation(.snappy(duration: 0.24)) {
                    rawStyle = newValue.rawValue
                }
            })
    }

    var body: some View {
        let sections = hubModel.sections
        let totalFollowedCount = sections.live.count + sections.updated.count + sections.others.count
        GeometryReader { proxy in
            let viewport = AdaptiveLayoutPolicy.viewport(for: proxy, kind: .content)
            let safeSize = viewport.safeSize
            let trailingChromeClearance = viewport.trailingChromeClearance
            let horizontalInset = AdaptiveLayoutPolicy.horizontalInset(
                for: safeSize.width, horizontalSizeClass: horizontalSizeClass,
                containerHeight: safeSize.height, adaptiveEnabled: true)
            let contentWidth = AdaptiveLayoutPolicy.centeredContentWidth(
                containerWidth: safeSize.width,
                maxContentWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                horizontalInset: horizontalInset)
            let columnCount = DynamicUPHubLayoutPolicy.gridColumnCount(
                for: contentWidth, horizontalSizeClass: horizontalSizeClass,
                isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
            let honeycombPattern = DynamicUPHubLayoutPolicy.honeycombRowPattern(
                for: contentWidth, horizontalSizeClass: horizontalSizeClass,
                isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
            let defaultUpdatedCap =
                displayStyle == .honeycomb
                ? DynamicUPHubLayoutPolicy.defaultHoneycombUpdatedPreviewCount(
                    wideCount: honeycombPattern.wide, narrowCount: honeycombPattern.narrow)
                : DynamicUPHubLayoutPolicy.defaultUpdatedPreviewCount(columnCount: columnCount)
            let visibleUpdated =
                (hubModel.isSearching || expandsUpdated)
                ? sections.updated : Array(sections.updated.prefix(defaultUpdatedCap))
            let othersTitle =
                hubModel.isSearching
                ? "匹配结果"
                : ((!sections.live.isEmpty || !sections.updated.isEmpty) ? "其余关注" : "全部关注")
            let othersCountText =
                (!hubModel.isSearching && (!sections.live.isEmpty || !sections.updated.isEmpty))
                ? "\(sections.others.count) · 共 \(totalFollowedCount) 位"
                : "\(sections.others.count)"

            ScrollView {
                Group {
                    if displayStyle == .honeycomb {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            workbenchSections(
                                sections: sections,
                                visibleUpdated: visibleUpdated,
                                defaultUpdatedCap: defaultUpdatedCap,
                                othersTitle: othersTitle,
                                othersCountText: othersCountText,
                                columnCount: columnCount,
                                contentWidth: contentWidth,
                                honeycombPattern: honeycombPattern)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            workbenchSections(
                                sections: sections,
                                visibleUpdated: visibleUpdated,
                                defaultUpdatedCap: defaultUpdatedCap,
                                othersTitle: othersTitle,
                                othersCountText: othersCountText,
                                columnCount: columnCount,
                                contentWidth: contentWidth,
                                honeycombPattern: honeycombPattern)
                        }
                    }
                }
                .adaptiveCenteredFeedContainer(
                    maxWidth: nil, fixedWidth: contentWidth, horizontalInset: horizontalInset,
                    trailingChromeClearance: trailingChromeClearance)
                .padding(.top, 4)
                .padding(.bottom, 18)
            }
            .modifier(DynamicAdaptiveBottomPadding(isRegularWidth: horizontalSizeClass == .regular))
            .onScrollGeometryChange(for: DynamicUPHubTitleScrollSample.self) { geometry in
                guard titleState != nil else { return .zero }
                let rawSum = geometry.contentOffset.y + geometry.contentInsets.top
                return DynamicUPHubTitleScrollSample.quantized(sum: rawSum, insetsTop: geometry.contentInsets.top)
            } action: { _, sample in
                titleState?.update(scrollSum: sample.sum, insetsTop: sample.insetsTop, isRefreshing: hubModel.isLoadingPortal)
            }
            .duoCoverFullWidthContainer()
            .defersRemoteImageLoadsDuringFastScroll()
            .background(Color(.systemGroupedBackground))
            .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)
            .refreshable { await hubModel.refresh(isLoggedIn: isLoggedIn) }
            .nativePullRefreshSensitivity()
        }
    }

    @ViewBuilder private func workbenchSections(
        sections: DynamicUPHubSections,
        visibleUpdated: [DynamicTopUploaderStripItem],
        defaultUpdatedCap: Int,
        othersTitle: String,
        othersCountText: String,
        columnCount: Int,
        contentWidth: CGFloat,
        honeycombPattern: (wide: Int, narrow: Int)
    ) -> some View {
        toolbarRow
            .padding(.bottom, 18)
        if hubModel.isLoadingPortal && sections.isEmpty {
            DynamicUPHubListSkeleton(rowCount: 6)
        } else if sections.isEmpty {
            DynamicUPHubEmptyView(
                isSearching: hubModel.isSearching,
                searchQuery: hubModel.selectionModel.searchQuery,
                onClearSearch: hubModel.clearSearch)
            .padding(.top, 36)
        } else {
            if !sections.live.isEmpty {
                liveSection(sections.live)
                    .padding(.bottom, 20)
            }
            if !sections.updated.isEmpty {
                updatedSectionContent(
                    items: visibleUpdated,
                    totalCount: sections.updated.count,
                    canToggleExpand: !hubModel.isSearching && sections.updated.count > defaultUpdatedCap,
                    columnCount: columnCount,
                    contentWidth: contentWidth,
                    honeycombPattern: honeycombPattern)
            }
            if !sections.others.isEmpty {
                othersSectionContent(
                    items: sections.others,
                    title: othersTitle,
                    countText: othersCountText,
                    columnCount: columnCount,
                    contentWidth: contentWidth,
                    honeycombPattern: honeycombPattern,
                    topSpacing: sections.updated.isEmpty ? 0 : 20)
            }
            DynamicUPHubPaginationFooter(hubModel: hubModel)
                .padding(.top, 18)
        }
    }

    private var toolbarRow: some View {
        HStack(spacing: 10) {
            DynamicUPHubSearchField(text: $hubModel.searchText, placeholder: "搜索已关注的 UP 主")
            if let me = hubModel.currentUserOwner {
                Button {
                    Haptics.light()
                    onSelectUP(me)
                } label: {
                    Text("我")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 40)
                        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(Color(.separator).opacity(0.24), lineWidth: 0.5)
                        }
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44)
                .accessibilityLabel("查看我的动态")
            }
            Menu {
                Picker("排布方式", selection: styleBinding) {
                    ForEach(DynamicUPHubDisplayStyle.allCases, id: \.self) { style in
                        Label(style.title, systemImage: style.systemImage).tag(style)
                    }
                }
                if displayStyle == .honeycomb {
                    Divider()
                    Button {
                        Haptics.light()
                        withAnimation(.snappy(duration: 0.22)) {
                            honeycombShowsLabels.toggle()
                        }
                    } label: {
                        Label(
                            honeycombShowsLabels ? "隐藏昵称（纯头像蜂窝）" : "显示头像昵称",
                            systemImage: honeycombShowsLabels ? "eye.slash" : "textformat")
                    }
                }
            } label: {
                Group {
                    if horizontalSizeClass == .compact {
                        Image(systemName: displayStyle.systemImage)
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 40, height: 40)
                    } else {
                        Label(displayStyle.title, systemImage: displayStyle.systemImage)
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 40)
                    }
                }
                .foregroundStyle(.primary)
                .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color(.separator).opacity(0.24), lineWidth: 0.5)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel("排布方式：\(displayStyle.title)")
            .accessibilityHint("轻点切换蜂窝、网格或列表视图")
            .accessibilityIdentifier("dynamic.up.hub.displayStyle")
        }
        .padding(.trailing, avoidsDuoCoverTrailingButton ? 58 : 0)
    }

    private func liveSection(_ items: [DynamicTopUploaderStripItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "正在直播", count: items.count,
                dotColor: DynamicUPHubPalette.liveAccent(for: colorScheme))
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(items) { item in
                        liveCard(item)
                    }
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }

    private func liveCard(_ item: DynamicTopUploaderStripItem) -> some View {
        let subtitle = item.liveRoom.flatMap { $0.title.isEmpty ? nil : $0.title } ?? "正在直播"
        return Button {
            Haptics.light()
            onSelectUP(item.owner)
        } label: {
            HStack(spacing: 11) {
                DynamicUPAvatarBadge(item: item, diameter: 44, showsUpdateDot: false, showsClassicLivePill: false)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.owner.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let liveRoom = item.liveRoom {
                        DynamicUPLiveRoomPill(
                            liveRoom: liveRoom, label: "看直播", compact: true,
                            onOpen: openLiveRoom?.closure, onPrewarm: prewarmLiveRoom?.closure)
                        .padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(width: 224, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color(.separator).opacity(0.22), lineWidth: 0.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.owner.name)，正在直播：\(subtitle)")
        .accessibilityHint("轻点查看动态，或使用看直播按钮进入直播间")
        .accessibilityActions {
            if let liveRoom = item.liveRoom, let openLiveRoom {
                Button("进入直播间") {
                    prewarmLiveRoom?(liveRoom)
                    openLiveRoom(liveRoom)
                }
            }
        }
        .contextMenu {
            DynamicUPContextMenuItems(
                item: item, onSelectUP: onSelectUP,
                onOpenLiveRoom: openLiveRoom?.closure, onOpenSpace: openVideoOwnerRoute?.closure)
        }
    }

    @ViewBuilder private func updatedSectionContent(
        items: [DynamicTopUploaderStripItem],
        totalCount: Int,
        canToggleExpand: Bool,
        columnCount: Int,
        contentWidth: CGFloat,
        honeycombPattern: (wide: Int, narrow: Int)
    ) -> some View {
        let dotColor =
            displayStyle == .honeycomb
            ? appTintColor
            : DynamicUPHubPalette.updateAccent(for: colorScheme)
        HStack {
            sectionHeader(title: "最近更新", countText: "\(totalCount)", dotColor: dotColor)
            Spacer()
            if canToggleExpand {
                Button {
                    Haptics.light()
                    withAnimation(.snappy(duration: 0.22)) { expandsUpdated.toggle() }
                } label: {
                    Text(expandsUpdated ? "收起" : "展开全部")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(expandsUpdated ? "收起最近更新" : "展开全部最近更新")
            }
        }
        .padding(.bottom, displayStyle == .honeycomb ? 6 : 10)
        collectionContent(
            items: items,
            columnCount: columnCount,
            contentWidth: contentWidth,
            honeycombPattern: honeycombPattern,
            isUpdatedSection: true)
    }

    @ViewBuilder private func othersSectionContent(
        items: [DynamicTopUploaderStripItem],
        title: String,
        countText: String,
        columnCount: Int,
        contentWidth: CGFloat,
        honeycombPattern: (wide: Int, narrow: Int),
        topSpacing: CGFloat
    ) -> some View {
        sectionHeader(title: title, countText: countText, dotColor: nil)
            .padding(.top, topSpacing)
            .padding(.bottom, displayStyle == .honeycomb ? 8 : 10)
        collectionContent(
            items: items,
            columnCount: columnCount,
            contentWidth: contentWidth,
            honeycombPattern: honeycombPattern,
            isUpdatedSection: false)
    }

    @ViewBuilder private func collectionContent(
        items: [DynamicTopUploaderStripItem],
        columnCount: Int,
        contentWidth: CGFloat,
        honeycombPattern: (wide: Int, narrow: Int),
        isUpdatedSection: Bool
    ) -> some View {
        switch displayStyle {
        case .honeycomb:
            honeycombRowsContent(
                items: items,
                contentWidth: contentWidth,
                wideCount: honeycombPattern.wide,
                narrowCount: honeycombPattern.narrow,
                isUpdatedSection: isUpdatedSection)
        case .list:
            let listCols = horizontalSizeClass == .regular ? 2 : 1
            let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: listCols)
            let prefetchStartIndex = max(0, items.count - max(4, listCols * 2))
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    listRow(item: item, showsUpdateDot: isUpdatedSection)
                        .onAppear {
                            guard !isUpdatedSection, index >= prefetchStartIndex, hubModel.canAutoLoadMore else { return }
                            Task { await hubModel.autoLoadMoreIfNeeded() }
                        }
                }
            }
        case .grid:
            let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: columnCount)
            let prefetchStartIndex = max(0, items.count - max(4, columnCount * 2))
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    gridCell(item: item, showsUpdateDot: isUpdatedSection)
                        .onAppear {
                            guard !isUpdatedSection, index >= prefetchStartIndex, hubModel.canAutoLoadMore else { return }
                            Task { await hubModel.autoLoadMoreIfNeeded() }
                        }
                }
            }
        }
    }

    @ViewBuilder private func honeycombRowsContent(
        items: [DynamicTopUploaderStripItem],
        contentWidth: CGFloat,
        wideCount: Int,
        narrowCount: Int,
        isUpdatedSection: Bool
    ) -> some View {
        let grouped = DynamicUPHubLayoutPolicy.honeycombRows(
            from: items, wideCount: wideCount, narrowCount: narrowCount)
        let rows: [DynamicUPHoneycombRow] = grouped.enumerated().map { index, rowItems in
            let firstID = rowItems.first?.id ?? "empty"
            return DynamicUPHoneycombRow(id: "\(isUpdatedSection ? "u" : "o")-\(index)-\(firstID)", items: rowItems)
        }
        let showsLabels = honeycombShowsLabels || dynamicTypeSize.isAccessibilitySize
        let itemSpacing: CGFloat = showsLabels ? 8 : 10
        let cellWidth = max(
            64,
            floor((contentWidth - itemSpacing * CGFloat(max(0, wideCount - 1))) / CGFloat(max(1, wideCount))))
        let maxAvatarBudget = max(48, cellWidth - 10)
        let preferredDiameter: CGFloat = {
            if isUpdatedSection { return showsLabels ? 62 : 66 }
            return showsLabels ? 56 : 60
        }()
        let avatarDiameter = min(preferredDiameter, maxAvatarBudget)
        let compactRowOverlap: CGFloat = showsLabels ? 0 : -10
        let reduceMotion = accessibilityReduceMotion

        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            HStack(alignment: .top, spacing: itemSpacing) {
                ForEach(row.items) { item in
                    honeycombNode(
                        item: item,
                        cellWidth: cellWidth,
                        avatarDiameter: avatarDiameter,
                        showsLabel: showsLabels)
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, index == 0 ? 0 : compactRowOverlap)
            .scrollTransition(.interactive(timingCurve: .easeInOut), axis: .vertical) { content, phase in
                let scale = DynamicUPHubLayoutPolicy.honeycombScrollTransitionScale(
                    phaseValue: phase.value,
                    reduceMotion: reduceMotion)
                return content.scaleEffect(scale)
            }
            .onAppear {
                guard !isUpdatedSection,
                    DynamicUPHubLayoutPolicy.shouldPrefetchMore(rowIndex: index, totalRows: rows.count),
                    hubModel.canAutoLoadMore
                else { return }
                Task { await hubModel.autoLoadMoreIfNeeded() }
            }
        }
    }

    private func honeycombNode(
        item: DynamicTopUploaderStripItem,
        cellWidth: CGFloat,
        avatarDiameter: CGFloat,
        showsLabel: Bool
    ) -> some View {
        let accessibilitySummary =
            item.isLive ? "\(item.owner.name)，正在直播"
            : (item.hasUpdate ? "\(item.owner.name)，有新动态" : item.owner.name)
        return Button {
            Haptics.light()
            onSelectUP(item.owner)
        } label: {
            VStack(spacing: 5) {
                DynamicUPAvatarBadge(
                    item: item,
                    diameter: avatarDiameter,
                    showsUpdateDot: false,
                    showsClassicLivePill: false,
                    ringStyle: .honeycomb)
                if showsLabel {
                    Text(item.owner.name)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, showsLabel ? 5 : 4)
            .padding(.horizontal, 2)
            .frame(width: cellWidth, alignment: .top)
            .frame(minHeight: 44)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityHint("轻点查看动态")
        .contextMenu {
            DynamicUPContextMenuItems(
                item: item, onSelectUP: onSelectUP,
                onOpenLiveRoom: openLiveRoom?.closure, onOpenSpace: openVideoOwnerRoute?.closure)
        }
    }

    private func gridCell(item: DynamicTopUploaderStripItem, showsUpdateDot: Bool) -> some View {
        let accessibilitySummary =
            item.isLive ? "\(item.owner.name)，正在直播"
            : (item.hasUpdate ? "\(item.owner.name)，有新动态" : item.owner.name)
        return Button {
            Haptics.light()
            onSelectUP(item.owner)
        } label: {
            VStack(spacing: 7) {
                DynamicUPAvatarBadge(
                    item: item, diameter: 58,
                    showsUpdateDot: showsUpdateDot, showsClassicLivePill: false)
                Text(item.owner.name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .frame(minHeight: 44)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityHint("轻点查看动态")
        .contextMenu {
            DynamicUPContextMenuItems(
                item: item, onSelectUP: onSelectUP,
                onOpenLiveRoom: openLiveRoom?.closure, onOpenSpace: openVideoOwnerRoute?.closure)
        }
    }

    private func listRow(item: DynamicTopUploaderStripItem, showsUpdateDot: Bool) -> some View {
        Button {
            Haptics.light()
            onSelectUP(item.owner)
        } label: {
            HStack(spacing: 12) {
                DynamicUPAvatarBadge(
                    item: item, diameter: 42,
                    showsUpdateDot: showsUpdateDot, showsClassicLivePill: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.owner.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(item.hasUpdate ? "有新动态" : "常看关注")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if item.hasUpdate && !item.isLive {
                    Text("有更新")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(DynamicUPHubPalette.updateAccent(for: colorScheme))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(DynamicUPHubPalette.updateSoftBackground(for: colorScheme), in: Capsule())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(minHeight: 58)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(.separator).opacity(0.20), lineWidth: 0.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            DynamicUPContextMenuItems(
                item: item, onSelectUP: onSelectUP,
                onOpenLiveRoom: openLiveRoom?.closure, onOpenSpace: openVideoOwnerRoute?.closure)
        }
    }

    private func sectionHeader(title: String, count: Int, dotColor: Color?) -> some View {
        sectionHeader(title: title, countText: "\(count)", dotColor: dotColor)
    }

    private func sectionHeader(title: String, countText: String, dotColor: Color?) -> some View {
        HStack(spacing: 7) {
            if let dotColor {
                Circle().fill(dotColor).frame(width: 7, height: 7).accessibilityHidden(true)
            }
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(countText)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Shared Components

private struct DynamicUPHubSearchField: View {
    @Binding var text: String
    let placeholder: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(placeholder, text: $text)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier("dynamic.up.hub.search")
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
        .overlay {
            Capsule().strokeBorder(Color(.separator).opacity(0.32), lineWidth: 0.6)
        }
    }
}

private struct DynamicUPAvatarBadge: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let item: DynamicTopUploaderStripItem
    let diameter: CGFloat
    let showsUpdateDot: Bool
    let showsClassicLivePill: Bool
    var ringStyle: DynamicUPAvatarRingStyle = .classic

    var body: some View {
        let usesHoneycombRing = ringStyle == .honeycomb
        let ringColor: Color = {
            if item.isLive { return DynamicUPHubPalette.liveAccent(for: colorScheme) }
            if item.hasUpdate {
                if usesHoneycombRing {
                    return appTintColor.opacity(colorSchemeContrast == .increased ? 0.95 : 0.88)
                }
                return DynamicUPHubPalette.updateAccent(for: colorScheme)
                    .opacity(colorSchemeContrast == .increased ? 0.85 : 0.48)
            }
            return Color(.separator).opacity(usesHoneycombRing ? 0.22 : 0.28)
        }()
        let lineWidth: CGFloat = {
            if item.isLive { return 2.2 }
            if item.hasUpdate { return usesHoneycombRing ? 2.1 : 1.8 }
            return 0.6
        }()
        let ringDiameter = diameter + (item.isLive || item.hasUpdate ? (usesHoneycombRing ? 6 : 5) : 0)
        let dotSize = max(10, round(diameter * 0.22))
        ZStack(alignment: .topTrailing) {
            ZStack {
                if item.isLive || item.hasUpdate {
                    Circle()
                        .stroke(ringColor, lineWidth: lineWidth)
                        .frame(width: ringDiameter, height: ringDiameter)
                }
                AvatarRemoteImage(urlString: item.owner.face, pixelSize: Int(diameter * 2.5)) {
                    Image(systemName: "person.crop.circle.fill")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(.tertiary)
                }
                .frame(width: diameter, height: diameter)
                .clipShape(Circle())
                .overlay {
                    if !item.isLive && !item.hasUpdate {
                        Circle().strokeBorder(ringColor, lineWidth: lineWidth)
                    }
                }
            }
            .frame(width: diameter + 6, height: diameter + 6)
            if showsUpdateDot && !usesHoneycombRing && !item.isLive && item.hasUpdate {
                Circle()
                    .fill(DynamicUPHubPalette.updateAccent(for: colorScheme))
                    .frame(width: dotSize, height: dotSize)
                    .overlay {
                        Circle().stroke(Color(.systemGroupedBackground), lineWidth: 1.5)
                    }
                    .offset(x: 1, y: -1)
                    .accessibilityHidden(true)
            }
            if showsClassicLivePill && item.isLive {
                Text("直播中")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(DynamicUPHubPalette.liveAccent(for: colorScheme), in: Capsule())
                    .offset(y: diameter * 0.62)
            }
        }
        .frame(width: diameter + 6, height: diameter + 6)
    }
}

private struct DynamicUPLiveRoomPill: View {
    @Environment(\.colorScheme) private var colorScheme
    let liveRoom: LiveRoom
    let label: String
    let compact: Bool
    let onOpen: ((LiveRoom) -> Void)?
    let onPrewarm: ((LiveRoom) -> Void)?

    @ViewBuilder var body: some View {
        let content = HStack(spacing: 3) {
            Text(label)
            Image(systemName: "arrow.up.right")
                .font(.system(size: compact ? 9 : 10, weight: .bold))
                .accessibilityHidden(true)
        }
        .font((compact ? Font.caption2 : Font.caption).weight(.semibold))
        .foregroundStyle(DynamicUPHubPalette.liveAccent(for: colorScheme))
        .padding(.horizontal, compact ? 8 : 11)
        .padding(.vertical, compact ? 4 : 6)
        .background(DynamicUPHubPalette.liveSoftBackground(for: colorScheme), in: Capsule())
        .contentShape(Capsule())

        if let onOpen {
            Button {
                Haptics.light()
                onPrewarm?(liveRoom)
                onOpen(liveRoom)
            } label: {
                content
            }
            .buttonStyle(.plain)
            .accessibilityLabel("进入直播间")
        } else {
            NavigationLink(value: liveRoom) {
                content
            }
            .buttonStyle(.plain)
            .accessibilityLabel("进入直播间")
        }
    }
}

private struct DynamicUPContextMenuItems: View {
    let item: DynamicTopUploaderStripItem
    let onSelectUP: (VideoOwner) -> Void
    let onOpenLiveRoom: ((LiveRoom) -> Void)?
    let onOpenSpace: ((VideoOwner) -> Void)?

    var body: some View {
        if item.owner.mid > 0 {
            Button {
                Haptics.light()
                onSelectUP(item.owner)
            } label: {
                Label("查看 TA 的动态", systemImage: "line.3.horizontal.decrease.circle")
            }
        }
        if let liveRoom = item.liveRoom, let onOpenLiveRoom {
            Button {
                Haptics.light()
                onOpenLiveRoom(liveRoom)
            } label: {
                Label("进入直播间", systemImage: "dot.radiowaves.left.and.right")
            }
        }
        if item.owner.mid > 0, let onOpenSpace {
            Button {
                Haptics.light()
                onOpenSpace(item.owner)
            } label: {
                Label("进入个人空间", systemImage: "person.crop.rectangle")
            }
        }
    }
}

private struct DynamicUPHubAutoLoadKey: Equatable {
    let isSearching: Bool
    let searchQuery: String
    let loadedCount: Int
    let canAutoLoad: Bool
}

private struct DynamicUPHubPaginationFooter: View {
    @ObservedObject var hubModel: DynamicUPHubModel

    var body: some View {
        let model = hubModel.selectionModel
        let searching = hubModel.isSearching
        let loading = searching ? model.isSearching : model.isLoading
        let hasMore = searching ? model.searchHasMore : model.hasMore
        let error = searching ? model.searchErrorMessage : model.errorMessage
        let loadedCount = searching ? model.searchOwners.count : model.owners.count
        let canAutoLoad = hubModel.canAutoLoadMore
        let triggerKey = DynamicUPHubAutoLoadKey(
            isSearching: searching,
            searchQuery: model.searchQuery,
            loadedCount: loadedCount,
            canAutoLoad: canAutoLoad)

        if loading || (hasMore && error == nil) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(searching ? "正在搜索关注 UP 主" : "正在加载更多关注")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .task(id: triggerKey) {
                guard canAutoLoad else { return }
                await hubModel.autoLoadMoreIfNeeded()
            }
        } else if let error {
            VStack(spacing: 6) {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Button {
                    Haptics.light()
                    Task { await hubModel.loadMore() }
                } label: {
                    Label("重新加载", systemImage: "arrow.clockwise")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 38)
                        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(Color(.separator).opacity(0.24), lineWidth: 0.5)
                        }
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
    }
}

private struct DynamicUPHubEmptyView: View {
    let isSearching: Bool
    let searchQuery: String
    let onClearSearch: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: isSearching ? "magnifyingglass" : "person.2")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text(isSearching ? "未找到「\(searchQuery)」" : "暂无关注的 UP 主")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if isSearching {
                Button("清除搜索") {
                    Haptics.light()
                    onClearSearch()
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .frame(minHeight: 36)
                .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                .buttonStyle(.plain)
                .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct DynamicUPHubListSkeleton: View {
    let rowCount: Int
    var body: some View {
        SkeletonLoadingContainer {
            VStack(spacing: 12) {
                ForEach(0..<rowCount, id: \.self) { _ in
                    HStack(spacing: 12) {
                        SkeletonBlock(width: 42, height: 42, shape: .circle)
                        VStack(alignment: .leading, spacing: 6) {
                            SkeletonBlock(width: 112, height: 12, shape: .capsule)
                            SkeletonBlock(width: 168, height: 10, shape: .capsule)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载关注的 UP 主")
    }
}
