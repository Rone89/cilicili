import Foundation
import SwiftUI
import UIKit

struct DailyPicksScreenContent: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @ObservedObject var holder: DailyPicksViewModelHolder
    @Binding var detailPath: NavigationPath
    let actionStore: HomeFeedScreenActionStore
    let launchConfiguration: HomeFeedLaunchConfiguration

    var body: some View {
        if let viewModel = holder.viewModel {
            DailyPicksView(
                viewModel: viewModel,
                detailPath: $detailPath,
                actionStore: actionStore,
                launchConfiguration: launchConfiguration)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemGroupedBackground))
                .task {
                    holder.configure(
                        api: dependencies.api,
                        libraryStore: dependencies.libraryStore,
                        sessionStore: dependencies.sessionStore)
                }
        }
    }
}

struct DailyPicksToolbar: ToolbarContent {
    @ObservedObject var viewModel: DailyPicksViewModel

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                Haptics.light()
                viewModel.isProfileSheetPresented = true
            } label: {
                Image(systemName: "person.text.rectangle")
            }
            .accessibilityLabel("查看我的标签画像")
            .accessibilityIdentifier("dailyPicks.toolbar.profile")

            Button {
                Task { await viewModel.rotateBatch() }
            } label: {
                if viewModel.isRefreshing {
                    ProgressView()
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
            }
            .disabled(viewModel.isLoading || viewModel.isRefreshing)
            .accessibilityLabel("换一批每日推荐")
            .accessibilityIdentifier("dailyPicks.toolbar.rotate")

            Menu {
                Picker(
                    "推荐风格",
                    selection: Binding(
                        get: { viewModel.recommendationStyle },
                        set: { viewModel.updateRecommendationStyle($0) }
                    )
                ) {
                    ForEach(DailyPicksRecommendationStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                Picker(
                    "时长筛选",
                    selection: Binding(
                        get: { viewModel.durationFilter },
                        set: { viewModel.updateDurationFilter($0) }
                    )
                ) {
                    ForEach(DailyPicksDurationFilter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                Picker(
                    "每个分区推荐条数",
                    selection: Binding(
                        get: { viewModel.itemsPerRegion },
                        set: { viewModel.updateItemsPerRegion($0) }
                    )
                ) {
                    ForEach(DailyPicksScoringConfiguration.validItemsPerRegionRange, id: \.self) { count in
                        Text("每区 \(count) 条").tag(count)
                    }
                }
                if viewModel.hasPreviousDayArchives {
                    Menu {
                        ForEach(viewModel.archivedDailySnapshots, id: \.dayKey) { item in
                            Button {
                                viewModel.selectArchiveDay(item.dayKey)
                            } label: {
                                let label = DailyPicksDayKey.relativeDisplayTitle(
                                    forDayKey: item.dayKey, generatedAt: item.generatedAt)
                                if viewModel.displayedSnapshot?.dayKey == item.dayKey {
                                    Label(label, systemImage: "checkmark")
                                } else {
                                    Text(label)
                                }
                            }
                        }
                    } label: {
                        Label("往期日报（近 7 天）", systemImage: "clock.arrow.circlepath")
                    }
                }
                Section {
                    Button {
                        viewModel.togglePoolSearch()
                    } label: {
                        Label(
                            viewModel.isPoolSearchPresented ? "收起池内快搜" : "在今日候选池中快搜",
                            systemImage: "magnifyingglass")
                    }
                    if viewModel.watchedDisplayedCount > 0 {
                        Button {
                            viewModel.dismissWatchedDisplayedVideos()
                        } label: {
                            Label(
                                "隐去已看并补齐（\(viewModel.watchedDisplayedCount)）",
                                systemImage: "checkmark.circle")
                        }
                    }
                    Button {
                        Haptics.light()
                        viewModel.isWeeklyReportSheetPresented = true
                    } label: {
                        Label(
                            viewModel.hasUnreadWeeklyReport ? "每周观看周报（新）" : "每周观看周报",
                            systemImage: "calendar.badge.clock")
                    }
                    Button {
                        Task { await viewModel.forceRefresh(bypassSignalCache: true) }
                    } label: {
                        Label("重新拉取并生成", systemImage: "arrow.clockwise")
                    }
                    .disabled(viewModel.isLoading || viewModel.isRefreshing)

                    if let snapshot = viewModel.snapshot, snapshot.batchIndex > 1 || !snapshot.hasRemainingCandidates {
                        Button {
                            viewModel.resetTodayBatch()
                        } label: {
                            Label("重置今日批次", systemImage: "arrow.uturn.backward")
                        }
                    }
                }
                Section {
                    if !viewModel.negativeFeedback.isEmpty {
                        Button {
                            viewModel.resetNegativeFeedback()
                        } label: {
                            Label(
                                "重置不感兴趣偏好（\(viewModel.negativeFeedback.totalAdjustmentCount)）",
                                systemImage: "arrow.counterclockwise")
                        }
                    }
                    Button(role: .destructive) {
                        viewModel.clearLocalCache()
                    } label: {
                        Label("清空今日推荐缓存", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("每日必看设置")
            .accessibilityIdentifier("dailyPicks.toolbar.menu")
        }
    }
}

nonisolated private struct DailyPicksViewportGeometry: Equatable, Sendable {
    let safeWidth: CGFloat
    let viewportHeight: CGFloat
    let trailingChromeClearance: CGFloat
}

private struct DailyPicksTitleScrollSample: Equatable {
    let offset: CGFloat
    let topInset: CGFloat
}

struct DailyPicksView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.feedChromeTitleState) private var titleState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.restrictsHomeFeedLayoutToAdaptiveGrid) private var restrictsHomeFeedLayoutToAdaptiveGrid
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
    @StateObject private var runtimeSettings = HomeRuntimeSettingsStore()
    @ObservedObject var viewModel: DailyPicksViewModel
    @Binding var detailPath: NavigationPath
    let actionStore: HomeFeedScreenActionStore
    let launchConfiguration: HomeFeedLaunchConfiguration

    @State private var viewportState = HomeFeedViewportState()
    @State private var trailingChromeClearance: CGFloat = 0
    @State private var selectedAnchorID: String = DailyPicksAnchorItem.todayID
    @State private var visibleAnchorIDs: Set<String> = []
    @State private var suppressScrollAnchorSyncUntil: Date = .distantPast

    private var effectiveLayout: HomeFeedLayout {
        let base = AdaptiveLayoutPolicy.effectiveHomeFeedLayout(
            runtimeSettings.homeFeedLayout, restrictsToAdaptiveGrid: restrictsHomeFeedLayoutToAdaptiveGrid)
        guard dynamicTypeSize.isAccessibilitySize else { return base }
        switch base {
        case .doubleColumn, .borderedDoubleColumn: return .singleColumn
        case .singleColumn, .borderedSingleColumn: return base
        }
    }

    private var layoutMetrics: HomeFeedLayoutMetrics {
        viewportState.layoutMetrics(
            for: effectiveLayout,
            horizontalSizeClass: horizontalSizeClass,
            coverAspectRatio: videoCoverAspectRatio)
    }

    private var preloadContext: HomeFeedPreloadContext {
        let store = dependencies.libraryStore
        return HomeFeedPreloadContext(
            api: dependencies.api,
            preferredQuality: store.effectivePreferredVideoQuality,
            cdnPreference: store.effectivePlaybackCDNPreference)
    }

    private var cardActions: HomeFeedContentActions {
        let context = preloadContext
        return HomeFeedContentActions(
            onVideoSelect: launchConfiguration.onVideoSelect,
            onVideoTap: { video in
                viewModel.markVideoOpened(video)
                actionStore.preload.beginPressedPreloadIfNeeded(for: video, context: context)
                actionStore.mode.openDetail(
                    for: video,
                    onVideoSelect: launchConfiguration.onVideoSelect,
                    appendDetailPath: { detailPath.append($0) })
            },
            onVideoPress: { video in
                actionStore.preload.beginPressedPreloadIfNeeded(for: video, context: context)
            },
            onCardAppear: { video, index in
                actionStore.preload.recordVisibleCard(video, index: index, context: context)
            },
            onCardDisappear: { video in
                actionStore.preload.recordCardDisappearance(video)
            },
            onLoadMore: { _ in },
            onRefreshFromLastSeenMarker: {},
            cardMenuActions: HomeVideoCardMenuActions(
                canAddWatchLater: dependencies.sessionStore.isLoggedIn,
                addToWatchLater: { video in await viewModel.addVideoToWatchLater(video) },
                openOwnerSpace: { owner in
                    if let openVideoOwnerRoute {
                        openVideoOwnerRoute(owner)
                    } else {
                        detailPath.append(owner)
                    }
                },
                onCopyText: { text, toast in
                    UIPasteboard.general.string = text
                    Haptics.success()
                    viewModel.presentTransientSuccessNotice(toast)
                },
                localNegativeFeedback: HomeVideoCardLocalFeedbackActions(
                    dislikeVideo: { video in viewModel.dislikeVideo(video) },
                    reduceRegionTitle: { video in viewModel.regionTitle(for: video) },
                    reduceRegion: { video in viewModel.reduceRegion(for: video) },
                    blockOwnerLocally: { owner in viewModel.blockOwnerLocally(owner) },
                    explainRecommendation: { video in viewModel.explainRecommendation(for: video) }
                )),
            recommendationFeedback: nil)
    }

    var body: some View {
        ScrollViewReader { proxy in
            scrollContent(scrollProxy: proxy)
                .overlay(alignment: .top) {
                    if let notice = viewModel.notice {
                        DailyPicksNoticeBanner(notice: notice) {
                            viewModel.clearNotice()
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: viewModel.notice?.id)
                .sheet(isPresented: $viewModel.isProfileSheetPresented) {
                    DailyPicksProfileSheet(viewModel: viewModel) { owner in
                        if let openVideoOwnerRoute {
                            openVideoOwnerRoute(owner)
                        } else {
                            detailPath.append(owner)
                        }
                    }
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                }
                .sheet(isPresented: $viewModel.isWeeklyReportSheetPresented) {
                    DailyPicksWeeklyReportSheet(viewModel: viewModel) { owner in
                        if let openVideoOwnerRoute {
                            openVideoOwnerRoute(owner)
                        } else {
                            detailPath.append(owner)
                        }
                    }
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                }
                .sheet(item: $viewModel.explainingVideo) { scored in
                    DailyPicksExplainSheet(viewModel: viewModel, scored: scored)
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                }
        }
    }

    private func updateScrollAnchorVisibility(id: String, isVisible: Bool, anchorItems: [DailyPicksAnchorItem]) {
        if isVisible {
            visibleAnchorIDs.insert(id)
        } else {
            visibleAnchorIDs.remove(id)
        }
        guard Date() >= suppressScrollAnchorSyncUntil else { return }
        if let firstVisible = anchorItems.first(where: { visibleAnchorIDs.contains($0.id) }),
            firstVisible.id != selectedAnchorID
        {
            selectedAnchorID = firstVisible.id
        }
    }

    private func scrollContent(scrollProxy: ScrollViewProxy) -> some View {
        let metrics = layoutMetrics
        return ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Color.clear.frame(height: 0).id("dailyPicks.top")

                if viewModel.isLoading, viewModel.snapshot == nil {
                    DailyPicksSummarySkeletonCard()
                        .adaptiveCenteredFeedContainer(
                            maxWidth: metrics.maxContentWidth ?? AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                            horizontalInset: metrics.singleColumnHorizontalPadding,
                            trailingChromeClearance: trailingChromeClearance)
                        .padding(.bottom, 16)
                    HomeFeedSkeletonSection(metrics: metrics, viewportHeight: viewportState.viewportHeight)
                        .padding(.trailing, trailingChromeClearance)
                } else if let errorMessage = viewModel.errorMessage, viewModel.snapshot == nil {
                    DailyPicksEmptyOrErrorCard(
                        title: "未能生成今日推荐",
                        message: errorMessage,
                        buttonTitle: "重新生成"
                    ) {
                        Task { await viewModel.forceRefresh() }
                    }
                    .adaptiveCenteredFeedContainer(
                        maxWidth: AdaptiveLayoutPolicy.singleColumnFeedMaxWidth,
                        horizontalInset: metrics.singleColumnHorizontalPadding,
                        trailingChromeClearance: trailingChromeClearance)
                    .padding(.top, 24)
                } else if let snapshot = viewModel.displayedSnapshot, !snapshot.isEmpty {
                    DailyPicksSummaryCard(
                        snapshot: snapshot,
                        isRefreshing: viewModel.isRefreshing,
                        isViewingArchive: viewModel.isViewingArchive,
                        availableArchives: viewModel.archivedDailySnapshots,
                        hasUnreadWeeklyReport: viewModel.hasUnreadWeeklyReport,
                        recommendationStyle: viewModel.recommendationStyle,
                        durationFilter: viewModel.durationFilter,
                        isPoolSearchPresented: viewModel.isPoolSearchPresented,
                        watchedDisplayedCount: viewModel.watchedDisplayedCount,
                        accentColor: appTintColor,
                        onSelectArchiveDay: { dayKey in
                            viewModel.selectArchiveDay(dayKey)
                            selectedAnchorID = DailyPicksAnchorItem.todayID
                            suppressScrollAnchorSyncUntil = Date().addingTimeInterval(0.45)
                        },
                        onSelectStyle: { style in
                            viewModel.updateRecommendationStyle(style)
                        },
                        onSelectDuration: { filter in
                            viewModel.updateDurationFilter(filter)
                        },
                        onTogglePoolSearch: {
                            viewModel.togglePoolSearch()
                        },
                        onOpenProfile: {
                            Haptics.light()
                            viewModel.isProfileSheetPresented = true
                        },
                        onOpenWeeklyReport: {
                            Haptics.light()
                            viewModel.isWeeklyReportSheetPresented = true
                        },
                        onDismissWatched: {
                            viewModel.dismissWatchedDisplayedVideos()
                        },
                        onRotate: {
                            Task {
                                await viewModel.rotateBatch()
                                selectedAnchorID = DailyPicksAnchorItem.todayID
                                suppressScrollAnchorSyncUntil = Date().addingTimeInterval(0.45)
                                if !reduceMotion {
                                    withAnimation(.smooth(duration: 0.25)) {
                                        scrollProxy.scrollTo("dailyPicks.top", anchor: .top)
                                    }
                                } else {
                                    scrollProxy.scrollTo("dailyPicks.top", anchor: .top)
                                }
                            }
                        }
                    )
                    .adaptiveCenteredFeedContainer(
                        maxWidth: metrics.maxContentWidth ?? AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                        horizontalInset: metrics.singleColumnHorizontalPadding,
                        trailingChromeClearance: trailingChromeClearance)
                    .padding(.bottom, 6)

                    if viewModel.isPoolSearchPresented {
                        DailyPicksPoolSearchBar(
                            query: $viewModel.poolSearchQuery,
                            poolCount: viewModel.cachedPoolCandidateCount,
                            accentColor: appTintColor
                        ) {
                            viewModel.togglePoolSearch()
                        }
                        .adaptiveCenteredFeedContainer(
                            maxWidth: metrics.maxContentWidth ?? AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                            horizontalInset: metrics.singleColumnHorizontalPadding,
                            trailingChromeClearance: trailingChromeClearance)
                        .padding(.bottom, 10)
                    }

                    if viewModel.isPoolSearchActive {
                        let searchResults = viewModel.poolSearchResults
                        HStack(alignment: .center, spacing: 8) {
                            DailyPicksSectionHeader(
                                title: "池内快搜结果",
                                systemImage: "magnifyingglass",
                                badgeText: "命中 \(searchResults.count) 条",
                                accentColor: appTintColor)
                            if !searchResults.isEmpty {
                                Button {
                                    openPortraitSwipeSession()
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "play.fill")
                                            .font(.caption2.weight(.semibold))
                                        Text("连刷")
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .foregroundStyle(appTintColor)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(appTintColor.opacity(0.11), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("dailyPicks.search.binge")
                            }
                        }
                        .adaptiveCenteredFeedContainer(
                            maxWidth: metrics.maxContentWidth ?? AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                            horizontalInset: metrics.singleColumnHorizontalPadding,
                            trailingChromeClearance: trailingChromeClearance)
                        .padding(.top, 4)
                        .padding(.bottom, 10)

                        if searchResults.isEmpty {
                            DailyPicksEmptyOrErrorCard(
                                title: "今日候选池暂未匹配到相关视频",
                                message: "试试换一个更短的关键词、UP 主名或分区名称。",
                                buttonTitle: "清空搜索词"
                            ) {
                                viewModel.poolSearchQuery = ""
                            }
                            .adaptiveCenteredFeedContainer(
                                maxWidth: AdaptiveLayoutPolicy.singleColumnFeedMaxWidth,
                                horizontalInset: metrics.singleColumnHorizontalPadding,
                                trailingChromeClearance: trailingChromeClearance)
                            .padding(.top, 8)
                            .padding(.bottom, 28)
                        } else {
                            DailyPicksVideoGroupGrid(
                                items: searchResults,
                                watchedBVIDs: viewModel.locallyWatchedBVIDs,
                                metrics: metrics,
                                trailingChromeClearance: trailingChromeClearance,
                                actions: cardActions)
                                .padding(.bottom, 28)
                        }
                    } else {
                    let anchorItems = DailyPicksAnchorItem.items(for: snapshot)
                    Section {
                        if !snapshot.todayPicks.isEmpty {
                            VStack(spacing: 0) {
                                HStack(alignment: .center, spacing: 8) {
                                    DailyPicksSectionHeader(
                                        title: "今日必看",
                                        systemImage: "sparkles",
                                        badgeText: "精选 \(snapshot.todayPicks.count) 条",
                                        accentColor: appTintColor)
                                    Button {
                                        openPortraitSwipeSession()
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "play.fill")
                                                .font(.caption2.weight(.semibold))
                                            Text("连刷")
                                                .font(.caption2.weight(.semibold))
                                        }
                                        .foregroundStyle(appTintColor)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(appTintColor.opacity(0.11), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("连刷今日必看视频")
                                    .accessibilityIdentifier("dailyPicks.today.binge")

                                    if dependencies.sessionStore.isLoggedIn {
                                        Button {
                                            Task { await viewModel.addTodayPicksToWatchLater() }
                                        } label: {
                                            HStack(spacing: 4) {
                                                if viewModel.isBatchAddingWatchLater {
                                                    ProgressView().controlSize(.mini)
                                                } else {
                                                    Image(systemName: "plus.rectangle.on.rectangle")
                                                        .font(.caption2.weight(.semibold))
                                                }
                                                Text("全部稍后再看")
                                                    .font(.caption2.weight(.medium))
                                            }
                                            .foregroundStyle(appTintColor)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(appTintColor.opacity(0.11), in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(viewModel.isBatchAddingWatchLater)
                                        .accessibilityIdentifier("dailyPicks.today.batchWatchLater")
                                    }
                                }
                                    .id(DailyPicksAnchorItem.todayScrollTargetID)
                                    .adaptiveCenteredFeedContainer(
                                        maxWidth: metrics.maxContentWidth ?? AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                                        horizontalInset: metrics.singleColumnHorizontalPadding,
                                        trailingChromeClearance: trailingChromeClearance)
                                    .padding(.top, 10)
                                    .padding(.bottom, 10)

                                DailyPicksVideoGroupGrid(
                                    items: snapshot.todayPicks,
                                    watchedBVIDs: viewModel.locallyWatchedBVIDs,
                                    metrics: metrics,
                                    trailingChromeClearance: trailingChromeClearance,
                                    actions: cardActions)
                                    .padding(.bottom, 24)
                            }
                            .onScrollVisibilityChange(threshold: 0.05) { isVisible in
                                updateScrollAnchorVisibility(
                                    id: DailyPicksAnchorItem.todayID, isVisible: isVisible, anchorItems: anchorItems)
                            }
                        }

                        if !snapshot.growthPicks.isEmpty {
                            VStack(spacing: 0) {
                                VStack(alignment: .leading, spacing: 4) {
                                    DailyPicksSectionHeader(
                                        title: "增长榜",
                                        systemImage: "chart.line.uptrend.xyaxis",
                                        badgeText: snapshot.hasMeasuredGrowthSnapshots
                                            ? "24h 实测 · \(snapshot.growthPicks.count) 条"
                                            : "日均估算 · \(snapshot.growthPicks.count) 条",
                                        accentColor: appTintColor)
                                    if !snapshot.hasMeasuredGrowthSnapshots {
                                        Text("首日按发布日均增速估算，本机积累 ≥12 小时快照后自动升级为 24h 实测增长")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .id(DailyPicksAnchorItem.growthScrollTargetID)
                                .adaptiveCenteredFeedContainer(
                                    maxWidth: metrics.maxContentWidth ?? AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                                    horizontalInset: metrics.singleColumnHorizontalPadding,
                                    trailingChromeClearance: trailingChromeClearance)
                                .padding(.bottom, 10)

                                DailyPicksVideoGroupGrid(
                                    items: snapshot.growthPicks,
                                    watchedBVIDs: viewModel.locallyWatchedBVIDs,
                                    metrics: metrics,
                                    trailingChromeClearance: trailingChromeClearance,
                                    actions: cardActions)
                                    .padding(.bottom, 24)
                            }
                            .onScrollVisibilityChange(threshold: 0.05) { isVisible in
                                updateScrollAnchorVisibility(
                                    id: DailyPicksAnchorItem.growthID, isVisible: isVisible, anchorItems: anchorItems)
                            }
                        }

                        ForEach(snapshot.regionSections) { section in
                            let anchorID = "region-\(section.regionID)"
                            VStack(spacing: 0) {
                                DailyPicksSectionHeader(
                                    title: section.title,
                                    systemImage: section.systemImage,
                                    badgeText: section.isPinned
                                        ? "已置顶 · \(section.items.count) 条"
                                        : (section.affinityScore >= 0.45
                                            ? "常看分区 · \(section.items.count) 条" : "\(section.items.count) 条"),
                                    accentColor: appTintColor)
                                    .id(DailyPicksAnchorItem.sectionScrollTargetID(regionID: section.regionID))
                                    .adaptiveCenteredFeedContainer(
                                        maxWidth: metrics.maxContentWidth ?? AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                                        horizontalInset: metrics.singleColumnHorizontalPadding,
                                        trailingChromeClearance: trailingChromeClearance)
                                    .padding(.bottom, 10)

                                DailyPicksVideoGroupGrid(
                                    items: section.items,
                                    watchedBVIDs: viewModel.locallyWatchedBVIDs,
                                    metrics: metrics,
                                    trailingChromeClearance: trailingChromeClearance,
                                    actions: cardActions)
                                    .padding(.bottom, 24)
                            }
                            .onScrollVisibilityChange(threshold: 0.05) { isVisible in
                                updateScrollAnchorVisibility(
                                    id: anchorID, isVisible: isVisible, anchorItems: anchorItems)
                            }
                        }
                    } header: {
                        if anchorItems.count > 1 {
                            DailyPicksAnchorChipBar(
                                items: anchorItems,
                                selectedID: selectedAnchorID,
                                horizontalInset: metrics.singleColumnHorizontalPadding,
                                trailingChromeClearance: trailingChromeClearance,
                                accentColor: appTintColor,
                                pinnedBackground: effectiveLayout.homeFeedBackground
                            ) { item in
                                selectedAnchorID = item.id
                                suppressScrollAnchorSyncUntil = Date().addingTimeInterval(0.45)
                                Haptics.light()
                                let anchor = UnitPoint(x: 0.5, y: 0.08)
                                if reduceMotion {
                                    scrollProxy.scrollTo(item.scrollTargetID, anchor: anchor)
                                } else {
                                    withAnimation(.smooth(duration: 0.28)) {
                                        scrollProxy.scrollTo(item.scrollTargetID, anchor: anchor)
                                    }
                                }
                            }
                        }
                    }

                    DailyPicksFooterActionView(
                        snapshot: snapshot,
                        isBusy: viewModel.isRefreshing || viewModel.isLoading,
                        isViewingArchive: viewModel.isViewingArchive,
                        onReturnToday: {
                            viewModel.selectArchiveDay(nil)
                            scrollProxy.scrollTo("dailyPicks.top", anchor: .top)
                        },
                        onRotate: {
                            Task {
                                await viewModel.rotateBatch()
                                scrollProxy.scrollTo("dailyPicks.top", anchor: .top)
                            }
                        },
                        onResetToday: {
                            viewModel.resetTodayBatch()
                            scrollProxy.scrollTo("dailyPicks.top", anchor: .top)
                        }
                    )
                    .adaptiveCenteredFeedContainer(
                        maxWidth: metrics.maxContentWidth ?? AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                        horizontalInset: metrics.singleColumnHorizontalPadding,
                        trailingChromeClearance: trailingChromeClearance)
                    .padding(.bottom, 28)
                    }
                } else {
                    DailyPicksEmptyOrErrorCard(
                        title: "今日必看准备就绪",
                        message: "结合你的观看记录、收藏、热门与分区榜单，在本地生成每日视频清单。",
                        buttonTitle: "立即生成今日推荐"
                    ) {
                        Task { await viewModel.forceRefresh() }
                    }
                    .adaptiveCenteredFeedContainer(
                        maxWidth: AdaptiveLayoutPolicy.singleColumnFeedMaxWidth,
                        horizontalInset: metrics.singleColumnHorizontalPadding,
                        trailingChromeClearance: trailingChromeClearance)
                    .padding(.top, 24)
                }
            }
        }
        .onGeometryChange(for: DailyPicksViewportGeometry.self) { geometry in
            let safeSize = AdaptiveLayoutPolicy.safeContentSize(for: geometry)
            return DailyPicksViewportGeometry(
                safeWidth: safeSize.width,
                viewportHeight: safeSize.height,
                trailingChromeClearance: AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: geometry))
        } action: { _, geometry in
            viewportState.updateFeedContainerWidth(geometry.safeWidth)
            _ = viewportState.updateViewportHeight(geometry.viewportHeight)
            if abs(trailingChromeClearance - geometry.trailingChromeClearance) > 0.5 {
                trailingChromeClearance = geometry.trailingChromeClearance
            }
        }
        .rootFloatingTabBarContentPadding()
        .contentMargins(.top, 0, for: .scrollContent)
        .onScrollGeometryChange(for: DailyPicksTitleScrollSample.self) { geometry in
            DailyPicksTitleScrollSample(
                offset: geometry.contentOffset.y + geometry.contentInsets.top,
                topInset: geometry.contentInsets.top)
        } action: { _, sample in
            titleState?.update(
                scrollSum: sample.offset,
                insetsTop: sample.topInset,
                isRefreshing: viewModel.isRefreshing)
        }
        .scrollsToTopOnRootTabReselection()
        .duoCoverFullWidthContainer()
        .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: titleState == nil)
        .scrollBounceBehavior(.always, axes: .vertical)
        .background(effectiveLayout.homeFeedBackground)
        .onAppear {
            viewModel.syncLocalWatchedState()
        }
        .task(
            id:
                "\(dependencies.sessionStore.isLoggedIn)|\(dependencies.sessionStore.user?.mid ?? dependencies.sessionStore.mainAccountMID ?? 0)"
        ) {
            await viewModel.loadIfNeeded()
        }
        .refreshable {
            await viewModel.forceRefresh()
        }
    }

    private func openPortraitSwipeSession() {
        guard let route = viewModel.makePortraitFeedRoute() else { return }
        Haptics.light()
        viewModel.markVideoOpened(route.startVideo)
        actionStore.preload.beginPressedPreloadIfNeeded(for: route.startVideo, context: preloadContext)
        detailPath.append(route)
    }
}

private struct DailyPicksSummaryCard: View {
    let snapshot: DailyPicksSnapshot
    let isRefreshing: Bool
    let isViewingArchive: Bool
    let availableArchives: [DailyPicksSnapshot]
    let hasUnreadWeeklyReport: Bool
    let recommendationStyle: DailyPicksRecommendationStyle
    let durationFilter: DailyPicksDurationFilter
    let isPoolSearchPresented: Bool
    let watchedDisplayedCount: Int
    let accentColor: Color
    let onSelectArchiveDay: (String?) -> Void
    let onSelectStyle: (DailyPicksRecommendationStyle) -> Void
    let onSelectDuration: (DailyPicksDurationFilter) -> Void
    let onTogglePoolSearch: () -> Void
    let onOpenProfile: () -> Void
    let onOpenWeeklyReport: () -> Void
    let onDismissWatched: () -> Void
    let onRotate: () -> Void

    private var summarySubtitle: String {
        if isViewingArchive {
            return "正在回看 \(DailyPicksDayKey.displayTitle(for: snapshot.generatedAt)) 历史清单 · 轻点日期或按钮返回今日"
        }
        if snapshot.isSignedIn, snapshot.profileSummary.totalSignalCount > 0 {
            let regions = snapshot.profileSummary.topRegionTitles
            if !regions.isEmpty {
                return "基于本机 \(snapshot.profileSummary.totalSignalCount) 条偏好信号 · 偏好 \(regions.joined(separator: " / "))"
            }
            return "基于本机 \(snapshot.profileSummary.totalSignalCount) 条观看与收藏信号生成"
        }
        if snapshot.isSignedIn {
            return "结合热门、全站与分区榜单在本地为你精选"
        }
        return "访客精选 · 登录后结合历史、收藏与关注生成专属清单"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                if availableArchives.count > 1 {
                    Menu {
                        ForEach(availableArchives, id: \.dayKey) { item in
                            Button {
                                onSelectArchiveDay(item.dayKey)
                            } label: {
                                let label = DailyPicksDayKey.relativeDisplayTitle(
                                    forDayKey: item.dayKey, generatedAt: item.generatedAt)
                                if item.dayKey == snapshot.dayKey {
                                    Label(label, systemImage: "checkmark")
                                } else {
                                    Text(label)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isViewingArchive ? "clock.arrow.circlepath" : "sparkles")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(accentColor)
                            Text("\(DailyPicksDayKey.displayTitle(for: snapshot.generatedAt))清单")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Image(systemName: "chevron.down")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("dailyPicks.header.archiveMenu")
                } else {
                    Label("\(DailyPicksDayKey.displayTitle(for: snapshot.generatedAt))清单", systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                }

                Text(isViewingArchive ? "往期归档" : "第 \(snapshot.batchIndex) 批")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(accentColor.opacity(0.12), in: Capsule())

                Spacer(minLength: 4)

                if isViewingArchive {
                    Button {
                        onSelectArchiveDay(nil)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.caption.weight(.semibold))
                            Text("返回今日")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(accentColor.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("dailyPicks.header.returnToday")
                } else {
                    Button(action: onRotate) {
                        HStack(spacing: 4) {
                            if isRefreshing {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.caption.weight(.semibold))
                            }
                            Text("换一批")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isRefreshing)
                    .accessibilityLabel("换一批今日推荐")
                    .accessibilityIdentifier("dailyPicks.header.rotate")
                }
            }

            HStack(alignment: .center, spacing: 6) {
                Text(summarySubtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(action: onOpenWeeklyReport) {
                    HStack(spacing: 3) {
                        if hasUnreadWeeklyReport {
                            Circle()
                                .fill(accentColor)
                                .frame(width: 6, height: 6)
                        }
                        Text("周报")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(accentColor.opacity(0.11), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hasUnreadWeeklyReport ? "查看每周观看周报，有新归档周报" : "查看每周观看周报")
                .accessibilityIdentifier("dailyPicks.summary.weekly")

                Button(action: onOpenProfile) {
                    HStack(spacing: 3) {
                        Text("画像")
                            .font(.caption.weight(.medium))
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(accentColor.opacity(0.11), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看我的标签画像")
                .accessibilityIdentifier("dailyPicks.summary.profile")
            }

            if !isViewingArchive {
                HStack(spacing: 8) {
                    Menu {
                        ForEach(DailyPicksRecommendationStyle.allCases) { style in
                            Button {
                                onSelectStyle(style)
                            } label: {
                                if style == recommendationStyle {
                                    Label(style.title, systemImage: "checkmark")
                                } else {
                                    Text(style.title)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: recommendationStyle.systemImage)
                                .font(.caption2.weight(.semibold))
                            Text("风格 · \(recommendationStyle.shortTitle)")
                                .font(.caption.weight(.medium))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(recommendationStyle == .balanced ? .secondary : accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            recommendationStyle == .balanced ? Color(.tertiarySystemFill) : accentColor.opacity(0.12),
                            in: Capsule())
                    }
                    .accessibilityIdentifier("dailyPicks.summary.styleFilter")

                    Menu {
                        ForEach(DailyPicksDurationFilter.allCases) { filter in
                            Button {
                                onSelectDuration(filter)
                            } label: {
                                if filter == durationFilter {
                                    Label(filter.title, systemImage: "checkmark")
                                } else {
                                    Text(filter.title)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "clock")
                                .font(.caption2.weight(.semibold))
                            Text(durationFilter == .all ? "时长 · 不限" : durationFilter.shortTitle)
                                .font(.caption.weight(.medium))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(durationFilter == .all ? .secondary : accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            durationFilter == .all ? Color(.tertiarySystemFill) : accentColor.opacity(0.12),
                            in: Capsule())
                    }
                    .accessibilityIdentifier("dailyPicks.summary.durationFilter")

                    Spacer(minLength: 0)

                    Button(action: onTogglePoolSearch) {
                        HStack(spacing: 4) {
                            Image(systemName: "magnifyingglass")
                                .font(.caption2.weight(.semibold))
                            Text(isPoolSearchPresented ? "收起" : "快搜")
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(isPoolSearchPresented ? accentColor : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            isPoolSearchPresented ? accentColor.opacity(0.12) : Color(.tertiarySystemFill),
                            in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isPoolSearchPresented ? "收起池内快搜" : "在今日候选池中快搜")
                    .accessibilityIdentifier("dailyPicks.summary.searchToggle")
                }
            }

            if !isViewingArchive, watchedDisplayedCount > 0 {
                Button(action: onDismissWatched) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accentColor)
                        Text("本批已看 \(watchedDisplayedCount) 条")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("隐去并补齐")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accentColor)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accentColor)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("dailyPicks.summary.dismissWatched")
            }

            if !snapshot.degradedSources.isEmpty {
                Label(
                    "部分数据源（\(snapshot.degradedSources.prefix(3).joined(separator: "、"))）暂不可用，已自动降级补全",
                    systemImage: "info.circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dailyPicks.summaryCard")
    }
}

private struct DailyPicksSummarySkeletonCard: View {
    var body: some View {
        SkeletonLoadingContainer {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.secondary.opacity(0.18))
                        .frame(width: 140, height: 18)
                    Spacer()
                    Capsule()
                        .fill(Color.secondary.opacity(0.16))
                        .frame(width: 72, height: 28)
                }
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.secondary.opacity(0.14))
                    .frame(height: 14)
                    .frame(maxWidth: 260)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

private struct DailyPicksSectionHeader: View {
    let title: String
    let systemImage: String
    let badgeText: String
    let accentColor: Color

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accentColor)
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
            Spacer(minLength: 6)
            Text(badgeText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct DailyPicksVideoGroupGrid: View {
    let items: [DailyPicksScoredVideo]
    let watchedBVIDs: Set<String>
    let metrics: HomeFeedLayoutMetrics
    let trailingChromeClearance: CGFloat
    let actions: HomeFeedContentActions

    var body: some View {
        let cells = items.enumerated().map { index, scored in
            HomeVideoCellModel(video: scored.videoItem, index: index)
        }
        if metrics.mode.isDoubleColumn {
            LazyVGrid(columns: metrics.feedColumns, spacing: metrics.feedSpacing) {
                ForEach(cells) { cell in
                    cardView(for: cell)
                }
            }
            .adaptiveCenteredFeedContainer(
                maxWidth: metrics.maxContentWidth,
                horizontalInset: metrics.feedHorizontalPadding,
                trailingChromeClearance: trailingChromeClearance)
        } else if metrics.singleColumnColumns.count > 1 {
            LazyVGrid(columns: metrics.singleColumnColumns, spacing: metrics.singleColumnGridSpacing) {
                ForEach(cells) { cell in
                    cardView(for: cell)
                }
            }
            .adaptiveCenteredFeedContainer(
                maxWidth: metrics.maxContentWidth,
                horizontalInset: metrics.singleColumnHorizontalPadding,
                trailingChromeClearance: trailingChromeClearance)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(cells) { cell in
                    cardView(for: cell)
                        .padding(.top, metrics.mode == .borderedSingleColumn ? 6 : (cell.index == 0 ? 0 : 9))
                        .padding(.bottom, metrics.mode == .borderedSingleColumn ? 6 : 14)
                }
            }
            .adaptiveCenteredFeedContainer(
                maxWidth: metrics.maxContentWidth,
                horizontalInset: metrics.singleColumnHorizontalPadding,
                trailingChromeClearance: trailingChromeClearance)
        }
    }

    @ViewBuilder
    private func cardView(for cell: HomeVideoCellModel) -> some View {
        let isWatched = watchedBVIDs.contains(cell.video.bvid)
        HomeFeedVideoCardButton(
            metrics: metrics, video: cell.video, display: cell.display, actions: actions,
            showsRecommendReason: true
        )
        .equatable()
        .overlay(alignment: .topLeading) {
            if isWatched {
                Label("已看", systemImage: "checkmark.circle.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.62), in: Capsule())
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
    }
}

nonisolated struct DailyPicksAnchorItem: Identifiable, Equatable, Sendable {
    static let todayID = "today"
    static let growthID = "growth"
    static let todayScrollTargetID = "dailyPicks.section.today"
    static let growthScrollTargetID = "dailyPicks.section.growth"

    let id: String
    let title: String
    let systemImage: String
    let scrollTargetID: String

    static func sectionScrollTargetID(regionID: Int) -> String {
        "dailyPicks.section.\(regionID)"
    }

    static func items(for snapshot: DailyPicksSnapshot) -> [Self] {
        var result: [Self] = []
        if !snapshot.todayPicks.isEmpty {
            result.append(
                DailyPicksAnchorItem(
                    id: todayID, title: "今日必看", systemImage: "sparkles", scrollTargetID: todayScrollTargetID))
        }
        if !snapshot.growthPicks.isEmpty {
            result.append(
                DailyPicksAnchorItem(
                    id: growthID, title: "增长榜", systemImage: "chart.line.uptrend.xyaxis",
                    scrollTargetID: growthScrollTargetID))
        }
        for section in snapshot.regionSections {
            result.append(
                DailyPicksAnchorItem(
                    id: "region-\(section.regionID)",
                    title: section.title,
                    systemImage: section.systemImage,
                    scrollTargetID: sectionScrollTargetID(regionID: section.regionID)))
        }
        return result
    }
}

private struct DailyPicksAnchorChipBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    let items: [DailyPicksAnchorItem]
    let selectedID: String
    let horizontalInset: CGFloat
    let trailingChromeClearance: CGFloat
    let accentColor: Color
    let pinnedBackground: Color
    let onSelect: (DailyPicksAnchorItem) -> Void

    var body: some View {
        ScrollViewReader { chipProxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(items) { item in
                        let isSelected = item.id == selectedID
                        Button {
                            onSelect(item)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: item.systemImage)
                                    .font(.caption.weight(.semibold))
                                Text(item.title)
                                    .font(.footnote.weight(isSelected ? .semibold : .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(isSelected ? softBadgeTextColor : .primary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .background(
                                isSelected ? accentColor.opacity(0.14) : Color(.secondarySystemGroupedBackground),
                                in: Capsule()
                            )
                            .overlay {
                                if isSelected {
                                    Capsule()
                                        .strokeBorder(accentColor.opacity(0.32), lineWidth: 0.75)
                                }
                            }
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .id(item.id)
                        .buttonStyle(.plain)
                        .frame(minHeight: 44)
                        .accessibilityLabel("跳转到\(item.title)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityIdentifier("dailyPicks.anchor.\(item.id)")
                    }
                }
                .padding(.leading, horizontalInset)
                .padding(.trailing, horizontalInset + trailingChromeClearance)
            }
            .padding(.vertical, 2)
            .background(pinnedBackground.opacity(0.95))
            .overlay(alignment: .bottom) {
                Divider().opacity(0.35)
            }
            .onChange(of: selectedID) { _, nextID in
                if reduceMotion {
                    chipProxy.scrollTo(nextID, anchor: .center)
                } else {
                    withAnimation(.smooth(duration: 0.22)) {
                        chipProxy.scrollTo(nextID, anchor: .center)
                    }
                }
            }
        }
        .accessibilityIdentifier("dailyPicks.anchorBar")
    }
}

private struct DailyPicksFooterActionView: View {
    let snapshot: DailyPicksSnapshot
    let isBusy: Bool
    let isViewingArchive: Bool
    let onReturnToday: () -> Void
    let onRotate: () -> Void
    let onResetToday: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            if isViewingArchive {
                Button(action: onReturnToday) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.uturn.backward")
                        Text("返回今日推荐清单")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 46)
                    .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("dailyPicks.footer.returnToday")
            } else {
                Button(action: snapshot.hasRemainingCandidates ? onRotate : onResetToday) {
                    HStack(spacing: 6) {
                        if isBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(
                                systemName: snapshot.hasRemainingCandidates
                                    ? "arrow.triangle.2.circlepath" : "arrow.uturn.backward")
                        }
                        Text(snapshot.hasRemainingCandidates ? "换一批今日推荐" : "重置今日批次")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 46)
                    .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
                .accessibilityIdentifier("dailyPicks.footer.action")
            }

            Text(
                isViewingArchive
                    ? "当前展示 \(DailyPicksDayKey.displayTitle(for: snapshot.generatedAt)) 往期本地归档 · 最近保留 7 天日报"
                    : "已排除本机已看内容与今日已展示的 \(snapshot.shownBVIDsToday.count) 条视频 · 所有画像仅保存在本机"
            )
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }
}

private struct DailyPicksEmptyOrErrorCard: View {
    let title: String
    let message: String
    let buttonTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(buttonTitle, action: action)
                .buttonStyle(.borderedProminent)
                .frame(minHeight: 44)
                .padding(.top, 4)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct DailyPicksPoolSearchBar: View {
    @Binding var query: String
    let poolCount: Int
    let accentColor: Color
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField("在今日 \(poolCount) 条候选池中快搜（标题 / UP / 标签）", text: $query)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .submitLabel(.search)
                    .accessibilityIdentifier("dailyPicks.search.field")
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空搜索词")
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 38)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button("取消", action: onClose)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(accentColor)
                .buttonStyle(.plain)
                .accessibilityIdentifier("dailyPicks.search.cancel")
        }
    }
}

private struct DailyPicksNoticeBanner: View {
    let notice: DailyPicksNotice
    let onDismiss: () -> Void

    private var iconName: String {
        switch notice.tone {
        case .success: "checkmark.circle.fill"
        case .failure: "exclamationmark.triangle.fill"
        case .info: "sparkles"
        }
    }

    var body: some View {
        Button(action: onDismiss) {
            HStack(spacing: 8) {
                Image(systemName: iconName)
                    .font(.subheadline.weight(.semibold))
                Text(notice.message)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: HomeTopBannerPresentationPolicy.minimumHitHeight)
            .biliGlassEffect(interactive: true, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
