import Foundation
import SwiftUI
import UIKit

enum DailyPicksPresentationPolicy {
    static let settingsToolbarSymbolName = "gear"
    static let settingsToolbarAccessibilityLabel = "每日必看设置"
    static let showsTopBarAvatarAlongsideSettings = true
    static let usesPullRefreshToRotateBatch = true
    static let minimumTapTargetHeight: CGFloat = 44
    static let summaryBottomSpacing: CGFloat = 18
    static let headerToGridSpacing: CGFloat = 12
    static let sectionSpacing: CGFloat = 28
    static let watchedBadgeBackdropOpacity: Double = 0.74
    static let growthEstimationCaption = "积累 12 小时快照后自动切换 24h 实测"

    static func usesGroupedCardSurface(for layout: HomeFeedLayout) -> Bool {
        switch layout {
        case .borderedSingleColumn, .borderedDoubleColumn:
            true
        case .singleColumn, .doubleColumn:
            false
        }
    }

    static func cardBackgroundColor(for layout: HomeFeedLayout) -> Color {
        usesGroupedCardSurface(for: layout)
            ? Color(.secondarySystemGroupedBackground)
            : Color(.secondarySystemBackground)
    }

    static func mastheadSubtitle(snapshot: DailyPicksSnapshot, isViewingArchive: Bool) -> String {
        if isViewingArchive {
            return "正在回看 \(DailyPicksDayKey.displayTitle(for: snapshot.generatedAt)) 历史清单 · 轻点日期切换或返回今日"
        }
        if snapshot.isSignedIn, snapshot.profileSummary.totalSignalCount > 0 {
            let regions = snapshot.profileSummary.topRegionTitles
            if !regions.isEmpty {
                return "常看 \(regions.joined(separator: " · ")) · 本机 \(snapshot.profileSummary.totalSignalCount) 条记录"
            }
            return "根据本机 \(snapshot.profileSummary.totalSignalCount) 条观看与收藏记录生成"
        }
        if snapshot.isSignedIn {
            return "结合热门与分区榜单在本机为你精选"
        }
        return "访客精选 · 登录后结合历史、收藏与关注生成专属清单"
    }
}

private struct DailyPicksCardSurfaceModifier: ViewModifier {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let backgroundColor: Color
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let isIncreased = colorSchemeContrast == .increased
        content
            .background(backgroundColor, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        Color(.separator).opacity(isIncreased ? 0.5 : 0.22),
                        lineWidth: isIncreased ? 1 : 0.5)
            }
    }
}

private struct DailyPicksTactileButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.975 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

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
        ToolbarItem(placement: .topBarTrailing) {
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
                        viewModel.isProfileSheetPresented = true
                    } label: {
                        Label("我的标签画像", systemImage: "person.text.rectangle")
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
                Label(
                    DailyPicksPresentationPolicy.settingsToolbarAccessibilityLabel,
                    systemImage: DailyPicksPresentationPolicy.settingsToolbarSymbolName
                )
                .labelStyle(.iconOnly)
                .foregroundStyle(.primary)
            }
            .tint(.primary)
            .foregroundStyle(.primary)
            .menuOrder(.fixed)
            .accessibilityLabel(DailyPicksPresentationPolicy.settingsToolbarAccessibilityLabel)
            .accessibilityIdentifier("dailyPicks.toolbar.settings")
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
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.feedChromeTitleState) private var titleState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.restrictsHomeFeedLayoutToAdaptiveGrid) private var restrictsHomeFeedLayoutToAdaptiveGrid
    @Environment(\.rootTabScrollRequest) private var rootTabScrollRequest
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
    @StateObject private var runtimeSettings = HomeRuntimeSettingsStore()
    @ObservedObject var viewModel: DailyPicksViewModel
    @Binding var detailPath: NavigationPath
    let actionStore: HomeFeedScreenActionStore
    let launchConfiguration: HomeFeedLaunchConfiguration

    @State private var viewportState = HomeFeedViewportState()
    @State private var trailingChromeClearance: CGFloat = 0
    @State private var isAtTop = true
    @State private var programmaticRefreshRequestID = 0
    @State private var lastReselectionScrollToTopAt: Date?

    private var effectiveLayout: HomeFeedLayout {
        let configuredLayout = runtimeSettings.currentSnapshot(fallback: dependencies.libraryStore).homeFeedLayout
        let base = AdaptiveLayoutPolicy.effectiveHomeFeedLayout(
            configuredLayout, restrictsToAdaptiveGrid: restrictsHomeFeedLayoutToAdaptiveGrid)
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
            cdnPreference: store.effectivePlaybackCDNPreference,
            codecPreference: store.videoCodecPreference,
            requiresHardwareDecode: store.forceHardwareDecodeEnabled,
            prefersBackupAudioURL: store.prefersBackupAudioURL,
            cookieHeader: dependencies.sessionStore.cookieHeader(),
            autoplayEnabled: store.videoDetailAutoplayEnabled)
    }

    private var cardActions: HomeFeedContentActions {
        let context = preloadContext
        return HomeFeedContentActions(
            onVideoSelect: launchConfiguration.onVideoSelect,
            onVideoTap: { video in
                viewModel.markVideoOpened(video)
                actionStore.preload.pauseVisiblePreload()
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

    private func scrollContent(scrollProxy: ScrollViewProxy) -> some View {
        let metrics = layoutMetrics
        let cardBackgroundColor = DailyPicksPresentationPolicy.cardBackgroundColor(for: effectiveLayout)
        return ScrollView {
            LazyVStack(spacing: 0) {
                Color.clear.frame(height: 0).id("dailyPicks.top")

                if viewModel.isLoading, viewModel.snapshot == nil {
                    DailyPicksSummarySkeletonCard(cardBackgroundColor: cardBackgroundColor)
                        .adaptiveCenteredFeedContainer(
                            maxWidth: metrics.maxContentWidth ?? AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                            horizontalInset: metrics.singleColumnHorizontalPadding,
                            trailingChromeClearance: trailingChromeClearance)
                        .padding(.bottom, DailyPicksPresentationPolicy.summaryBottomSpacing)
                    HomeFeedSkeletonSection(metrics: metrics, viewportHeight: viewportState.viewportHeight)
                        .padding(.trailing, trailingChromeClearance)
                } else if let errorMessage = viewModel.errorMessage, viewModel.snapshot == nil {
                    DailyPicksEmptyOrErrorCard(
                        title: "未能生成今日推荐",
                        message: errorMessage,
                        buttonTitle: "重新生成",
                        cardBackgroundColor: cardBackgroundColor,
                        buttonTintColor: appTintFillColor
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
                        watchedDisplayedCount: viewModel.watchedDisplayedCount,
                        cardBackgroundColor: cardBackgroundColor,
                        accentTintColor: appTintColor,
                        softBadgeTextColor: softBadgeTextColor,
                        onSelectArchiveDay: { dayKey in
                            viewModel.selectArchiveDay(dayKey)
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
                    .padding(.bottom, DailyPicksPresentationPolicy.summaryBottomSpacing)

                    if viewModel.isPoolSearchPresented {
                        DailyPicksPoolSearchBar(
                            query: $viewModel.poolSearchQuery,
                            poolCount: viewModel.cachedPoolCandidateCount,
                            cardBackgroundColor: cardBackgroundColor
                        ) {
                            viewModel.togglePoolSearch()
                        }
                        .adaptiveCenteredFeedContainer(
                            maxWidth: metrics.maxContentWidth ?? AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                            horizontalInset: metrics.singleColumnHorizontalPadding,
                            trailingChromeClearance: trailingChromeClearance)
                        .padding(.bottom, 12)
                    }

                    if viewModel.isPoolSearchActive {
                        let searchResults = viewModel.poolSearchResults
                        DailyPicksSearchHeaderRow(
                            resultCount: searchResults.count,
                            accentTintColor: appTintColor,
                            softBadgeTextColor: softBadgeTextColor,
                            onBinge: openPortraitSwipeSession
                        )
                        .adaptiveCenteredFeedContainer(
                            maxWidth: metrics.maxContentWidth ?? AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                            horizontalInset: metrics.singleColumnHorizontalPadding,
                            trailingChromeClearance: trailingChromeClearance)
                        .padding(.bottom, DailyPicksPresentationPolicy.headerToGridSpacing)

                        if searchResults.isEmpty {
                            DailyPicksEmptyOrErrorCard(
                                title: "今日候选池暂未匹配到相关视频",
                                message: "试试换一个更短的关键词、UP 主名或分区名称。",
                                buttonTitle: "清空搜索词",
                                cardBackgroundColor: cardBackgroundColor,
                                buttonTintColor: appTintFillColor
                            ) {
                                viewModel.poolSearchQuery = ""
                            }
                            .adaptiveCenteredFeedContainer(
                                maxWidth: AdaptiveLayoutPolicy.singleColumnFeedMaxWidth,
                                horizontalInset: metrics.singleColumnHorizontalPadding,
                                trailingChromeClearance: trailingChromeClearance)
                            .padding(.top, 8)
                            .padding(.bottom, DailyPicksPresentationPolicy.sectionSpacing)
                        } else {
                            DailyPicksVideoGroupGrid(
                                items: searchResults,
                                watchedBVIDs: viewModel.locallyWatchedBVIDs,
                                metrics: metrics,
                                trailingChromeClearance: trailingChromeClearance,
                                actions: cardActions)
                                .padding(.bottom, DailyPicksPresentationPolicy.sectionSpacing)
                        }
                    } else {
                        if !snapshot.todayPicks.isEmpty {
                            DailyPicksTodayHeaderRow(
                                count: snapshot.todayPicks.count,
                                canBatchAddWatchLater: dependencies.sessionStore.isLoggedIn,
                                isBatchAddingWatchLater: viewModel.isBatchAddingWatchLater,
                                accentTintColor: appTintColor,
                                softBadgeTextColor: softBadgeTextColor,
                                onBinge: openPortraitSwipeSession,
                                onBatchAddWatchLater: {
                                    Task { await viewModel.addTodayPicksToWatchLater() }
                                }
                            )
                            .adaptiveCenteredFeedContainer(
                                maxWidth: metrics.maxContentWidth ?? AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                                horizontalInset: metrics.singleColumnHorizontalPadding,
                                trailingChromeClearance: trailingChromeClearance)
                            .padding(.bottom, DailyPicksPresentationPolicy.headerToGridSpacing)

                            DailyPicksVideoGroupGrid(
                                items: snapshot.todayPicks,
                                watchedBVIDs: viewModel.locallyWatchedBVIDs,
                                metrics: metrics,
                                trailingChromeClearance: trailingChromeClearance,
                                actions: cardActions)
                                .padding(.bottom, DailyPicksPresentationPolicy.sectionSpacing)
                        }

                        if !snapshot.growthPicks.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                DailyPicksSectionHeader(
                                    title: "增长榜",
                                    systemImage: "chart.line.uptrend.xyaxis",
                                    badgeText: snapshot.hasMeasuredGrowthSnapshots
                                        ? "24h 实测 · \(snapshot.growthPicks.count) 条"
                                        : "日均估算 · \(snapshot.growthPicks.count) 条")
                                if !snapshot.hasMeasuredGrowthSnapshots {
                                    Text(DailyPicksPresentationPolicy.growthEstimationCaption)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .adaptiveCenteredFeedContainer(
                                maxWidth: metrics.maxContentWidth ?? AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                                horizontalInset: metrics.singleColumnHorizontalPadding,
                                trailingChromeClearance: trailingChromeClearance)
                            .padding(.bottom, DailyPicksPresentationPolicy.headerToGridSpacing)

                            DailyPicksVideoGroupGrid(
                                items: snapshot.growthPicks,
                                watchedBVIDs: viewModel.locallyWatchedBVIDs,
                                metrics: metrics,
                                trailingChromeClearance: trailingChromeClearance,
                                actions: cardActions)
                                .padding(.bottom, DailyPicksPresentationPolicy.sectionSpacing)
                        }

                        ForEach(snapshot.regionSections) { section in
                            DailyPicksSectionHeader(
                                title: section.title,
                                systemImage: section.systemImage,
                                badgeText: section.isPinned
                                    ? "已置顶 · \(section.items.count) 条"
                                    : (section.affinityScore >= 0.45
                                        ? "常看分区 · \(section.items.count) 条" : "\(section.items.count) 条"))
                                .adaptiveCenteredFeedContainer(
                                    maxWidth: metrics.maxContentWidth ?? AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                                    horizontalInset: metrics.singleColumnHorizontalPadding,
                                    trailingChromeClearance: trailingChromeClearance)
                                .padding(.bottom, DailyPicksPresentationPolicy.headerToGridSpacing)

                            DailyPicksVideoGroupGrid(
                                items: section.items,
                                watchedBVIDs: viewModel.locallyWatchedBVIDs,
                                metrics: metrics,
                                trailingChromeClearance: trailingChromeClearance,
                                actions: cardActions)
                                .padding(.bottom, DailyPicksPresentationPolicy.sectionSpacing)
                        }

                        DailyPicksFooterActionView(
                            snapshot: snapshot,
                            isBusy: viewModel.isRefreshing || viewModel.isLoading,
                            isViewingArchive: viewModel.isViewingArchive,
                            cardBackgroundColor: cardBackgroundColor,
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
                        .padding(.bottom, DailyPicksPresentationPolicy.sectionSpacing)
                    }
                } else {
                    DailyPicksEmptyOrErrorCard(
                        title: "今日必看准备就绪",
                        message: "结合你的观看记录、收藏、热门与分区榜单，在本机生成每日视频清单。",
                        buttonTitle: "立即生成今日推荐",
                        cardBackgroundColor: cardBackgroundColor,
                        buttonTintColor: appTintFillColor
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
            .background {
                NativeFeedRefreshControlTrigger(
                    requestID: programmaticRefreshRequestID,
                    action: { await viewModel.refreshByRotatingBatch() }
                ).frame(width: 0, height: 0)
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
            let atTop = sample.offset <= 0.5
            if isAtTop != atTop { isAtTop = atTop }
            titleState?.update(
                scrollSum: sample.offset,
                insetsTop: sample.topInset,
                isRefreshing: viewModel.isRefreshing)
        }
        .onChange(of: rootTabScrollRequest) { _, request in
            guard request != nil else { return }
            let now = Date()
            let isRapidFollowUpTap =
                lastReselectionScrollToTopAt.map { now.timeIntervalSince($0) <= 1.0 } ?? false
            if isAtTop || isRapidFollowUpTap {
                lastReselectionScrollToTopAt = nil
                titleState?.reset()
                if !isAtTop {
                    if reduceMotion {
                        scrollProxy.scrollTo("dailyPicks.top", anchor: .top)
                    } else {
                        withAnimation(.smooth(duration: 0.28)) {
                            scrollProxy.scrollTo("dailyPicks.top", anchor: .top)
                        }
                    }
                }
                if !viewModel.isRefreshing, !viewModel.isLoading {
                    programmaticRefreshRequestID &+= 1
                }
            } else {
                lastReselectionScrollToTopAt = now
                titleState?.reset()
                if reduceMotion {
                    scrollProxy.scrollTo("dailyPicks.top", anchor: .top)
                } else {
                    withAnimation(.smooth(duration: 0.34)) {
                        scrollProxy.scrollTo("dailyPicks.top", anchor: .top)
                    }
                }
            }
        }
        .duoCoverFullWidthContainer()
        .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: titleState == nil)
        .scrollBounceBehavior(.always, axes: .vertical)
        .background(effectiveLayout.homeFeedBackground)
        .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: effectiveLayout)
        .onAppear {
            runtimeSettings.bind(dependencies.libraryStore)
            viewModel.syncLocalWatchedState()
        }
        .task(
            id:
                "\(dependencies.sessionStore.isLoggedIn)|\(dependencies.sessionStore.user?.mid ?? dependencies.sessionStore.mainAccountMID ?? 0)"
        ) {
            runtimeSettings.bind(dependencies.libraryStore)
            await viewModel.loadIfNeeded()
        }
        .refreshable {
            await viewModel.refreshByRotatingBatch()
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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let snapshot: DailyPicksSnapshot
    let isRefreshing: Bool
    let isViewingArchive: Bool
    let availableArchives: [DailyPicksSnapshot]
    let hasUnreadWeeklyReport: Bool
    let watchedDisplayedCount: Int
    let cardBackgroundColor: Color
    let accentTintColor: Color
    let softBadgeTextColor: Color
    let onSelectArchiveDay: (String?) -> Void
    let onOpenProfile: () -> Void
    let onOpenWeeklyReport: () -> Void
    let onDismissWatched: () -> Void
    let onRotate: () -> Void

    private var dateTitle: String {
        DailyPicksDayKey.displayTitle(for: snapshot.generatedAt)
    }

    private var batchMetaText: String {
        isViewingArchive ? "往期归档" : "第 \(snapshot.batchIndex) 批 · 每日精选"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        mastheadDateControl
                        Text(batchMetaText)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        mastheadDateControl
                        Spacer(minLength: 8)
                        Text(batchMetaText)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }

                Text(DailyPicksPresentationPolicy.mastheadSubtitle(snapshot: snapshot, isViewingArchive: isViewingArchive))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !isViewingArchive, watchedDisplayedCount > 0 {
                    Button(action: onDismissWatched) {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(softBadgeTextColor)
                                .accessibilityHidden(true)
                            Text("本批已看 \(watchedDisplayedCount) 条")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.primary)
                                .monospacedDigit()
                            Spacer(minLength: 6)
                            HStack(spacing: 3) {
                                Text("隐去并补齐")
                                    .font(.footnote.weight(.semibold))
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .accessibilityHidden(true)
                            }
                            .foregroundStyle(softBadgeTextColor)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: DailyPicksPresentationPolicy.minimumTapTargetHeight)
                        .background(accentTintColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(DailyPicksTactileButtonStyle())
                    .padding(.top, 4)
                    .accessibilityIdentifier("dailyPicks.summary.dismissWatched")
                }

                if !snapshot.degradedSources.isEmpty {
                    Label(
                        "部分数据源（\(snapshot.degradedSources.prefix(3).joined(separator: "、"))）暂不可用，已自动补全",
                        systemImage: "info.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
                }
            }
            .padding(.bottom, 12)

            Divider()
                .opacity(0.75)

            actionStrip
                .padding(.top, 4)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(DailyPicksCardSurfaceModifier(backgroundColor: cardBackgroundColor, cornerRadius: 18))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dailyPicks.summaryCard")
    }

    @ViewBuilder
    private var mastheadDateControl: some View {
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
                    Text(dateTitle)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: DailyPicksPresentationPolicy.minimumTapTargetHeight, alignment: .leading)
                .contentShape(Rectangle())
            }
            .padding(.vertical, -10)
            .accessibilityLabel("\(dateTitle)日报，轻点切换往期归档")
            .accessibilityIdentifier("dailyPicks.header.archiveMenu")
        } else {
            Text(dateTitle)
                .font(.headline.weight(.semibold))
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder
    private var actionStrip: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                primaryActionButton(alignedLeading: true)
                weeklyReportButton(alignedLeading: true)
                profileButton(alignedLeading: true)
            }
        } else {
            HStack(spacing: 4) {
                primaryActionButton(alignedLeading: false)
                weeklyReportButton(alignedLeading: false)
                profileButton(alignedLeading: false)
            }
        }
    }

    @ViewBuilder
    private func primaryActionButton(alignedLeading: Bool) -> some View {
        if isViewingArchive {
            Button {
                onSelectArchiveDay(nil)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.footnote.weight(.semibold))
                        .accessibilityHidden(true)
                    Text("返回今日")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(softBadgeTextColor)
                .frame(
                    maxWidth: .infinity,
                    minHeight: DailyPicksPresentationPolicy.minimumTapTargetHeight,
                    alignment: alignedLeading ? .leading : .center
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(DailyPicksTactileButtonStyle())
            .accessibilityIdentifier("dailyPicks.header.returnToday")
        } else {
            Button(action: onRotate) {
                HStack(spacing: 5) {
                    if isRefreshing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    Text("换一批")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .frame(
                    maxWidth: .infinity,
                    minHeight: DailyPicksPresentationPolicy.minimumTapTargetHeight,
                    alignment: alignedLeading ? .leading : .center
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(DailyPicksTactileButtonStyle())
            .disabled(isRefreshing)
            .accessibilityLabel("换一批今日推荐")
            .accessibilityIdentifier("dailyPicks.header.rotate")
        }
    }

    private func weeklyReportButton(alignedLeading: Bool) -> some View {
        Button(action: onOpenWeeklyReport) {
            HStack(spacing: 5) {
                Image(systemName: "calendar")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .overlay(alignment: .topTrailing) {
                        if hasUnreadWeeklyReport {
                            Circle()
                                .fill(softBadgeTextColor)
                                .frame(width: 6, height: 6)
                                .offset(x: 3, y: -2)
                        }
                    }
                    .accessibilityHidden(true)
                Text("周报")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(
                maxWidth: .infinity,
                minHeight: DailyPicksPresentationPolicy.minimumTapTargetHeight,
                alignment: alignedLeading ? .leading : .center
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(DailyPicksTactileButtonStyle())
        .accessibilityLabel(hasUnreadWeeklyReport ? "查看每周观看周报，有新归档周报" : "查看每周观看周报")
        .accessibilityIdentifier("dailyPicks.summary.weekly")
    }

    private func profileButton(alignedLeading: Bool) -> some View {
        Button(action: onOpenProfile) {
            HStack(spacing: 5) {
                Image(systemName: "person.text.rectangle")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("画像")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(
                maxWidth: .infinity,
                minHeight: DailyPicksPresentationPolicy.minimumTapTargetHeight,
                alignment: alignedLeading ? .leading : .center
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(DailyPicksTactileButtonStyle())
        .accessibilityLabel("查看我的标签画像")
        .accessibilityIdentifier("dailyPicks.summary.profile")
    }
}

private struct DailyPicksSummarySkeletonCard: View {
    let cardBackgroundColor: Color

    var body: some View {
        SkeletonLoadingContainer {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.secondary.opacity(0.18))
                        .frame(width: 88, height: 18)
                    Spacer()
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.secondary.opacity(0.14))
                        .frame(width: 108, height: 14)
                }
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.secondary.opacity(0.14))
                    .frame(height: 14)
                    .frame(maxWidth: 230)
                Divider().opacity(0.6)
                HStack(spacing: 12) {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.secondary.opacity(0.14))
                            .frame(height: 16)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 36)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(DailyPicksCardSurfaceModifier(backgroundColor: cardBackgroundColor, cornerRadius: 18))
        }
    }
}

private struct DailyPicksTodayHeaderRow: View {
    let count: Int
    let canBatchAddWatchLater: Bool
    let isBatchAddingWatchLater: Bool
    let accentTintColor: Color
    let softBadgeTextColor: Color
    let onBinge: () -> Void
    let onBatchAddWatchLater: () -> Void

    private var titleBlock: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("今日必看")
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
            Text("\(count) 条")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var controlsBlock: some View {
        HStack(spacing: 6) {
            Button(action: onBinge) {
                HStack(spacing: 4) {
                    Image(systemName: "play.fill")
                        .font(.caption2.weight(.bold))
                        .accessibilityHidden(true)
                    Text("连刷")
                        .font(.footnote.weight(.semibold))
                }
                .foregroundStyle(softBadgeTextColor)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(accentTintColor.opacity(0.12), in: Capsule())
                .frame(minHeight: DailyPicksPresentationPolicy.minimumTapTargetHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(DailyPicksTactileButtonStyle())
            .accessibilityLabel("连刷今日必看视频")
            .accessibilityIdentifier("dailyPicks.today.binge")

            if canBatchAddWatchLater {
                Button(action: onBatchAddWatchLater) {
                    Group {
                        if isBatchAddingWatchLater {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "plus.rectangle.on.rectangle")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                    }
                    .frame(width: 32, height: 32)
                    .background(Color(.tertiarySystemFill), in: Circle())
                    .frame(
                        minWidth: DailyPicksPresentationPolicy.minimumTapTargetHeight,
                        minHeight: DailyPicksPresentationPolicy.minimumTapTargetHeight
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(DailyPicksTactileButtonStyle())
                .disabled(isBatchAddingWatchLater)
                .padding(.trailing, -6)
                .accessibilityLabel(isBatchAddingWatchLater ? "正在加入稍后再看" : "将今日必看全部加入稍后再看")
                .accessibilityIdentifier("dailyPicks.today.batchWatchLater")
            }
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 8) {
                titleBlock
                Spacer(minLength: 8)
                controlsBlock
            }
            VStack(alignment: .leading, spacing: 6) {
                titleBlock
                controlsBlock
            }
        }
    }
}

private struct DailyPicksSearchHeaderRow: View {
    let resultCount: Int
    let accentTintColor: Color
    let softBadgeTextColor: Color
    let onBinge: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            DailyPicksSectionHeader(
                title: "池内快搜结果",
                systemImage: "magnifyingglass",
                badgeText: "命中 \(resultCount) 条")
            if resultCount > 0 {
                Button(action: onBinge) {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill")
                            .font(.caption2.weight(.bold))
                            .accessibilityHidden(true)
                        Text("连刷")
                            .font(.footnote.weight(.semibold))
                    }
                    .foregroundStyle(softBadgeTextColor)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .background(accentTintColor.opacity(0.12), in: Capsule())
                    .frame(minHeight: DailyPicksPresentationPolicy.minimumTapTargetHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DailyPicksTactileButtonStyle())
                .accessibilityLabel("连刷当前快搜结果")
                .accessibilityIdentifier("dailyPicks.search.binge")
            }
        }
    }
}

private struct DailyPicksSectionHeader: View {
    let title: String
    let systemImage: String
    let badgeText: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
            Spacer(minLength: 6)
            Text(badgeText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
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
                    .background(
                        .black.opacity(DailyPicksPresentationPolicy.watchedBadgeBackdropOpacity), in: Capsule()
                    )
                    .overlay {
                        Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                    }
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct DailyPicksFooterActionView: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let snapshot: DailyPicksSnapshot
    let isBusy: Bool
    let isViewingArchive: Bool
    let cardBackgroundColor: Color
    let onReturnToday: () -> Void
    let onRotate: () -> Void
    let onResetToday: () -> Void

    var body: some View {
        let isIncreased = colorSchemeContrast == .increased
        VStack(spacing: 10) {
            if isViewingArchive {
                Button(action: onReturnToday) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.uturn.backward")
                            .accessibilityHidden(true)
                        Text("返回今日推荐清单")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 46)
                    .background(cardBackgroundColor, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(
                            Color(.separator).opacity(isIncreased ? 0.5 : 0.22),
                            lineWidth: isIncreased ? 1 : 0.5)
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(DailyPicksTactileButtonStyle())
                .accessibilityIdentifier("dailyPicks.footer.returnToday")
            } else {
                Button(action: snapshot.hasRemainingCandidates ? onRotate : onResetToday) {
                    HStack(spacing: 6) {
                        if isBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(
                                systemName: snapshot.hasRemainingCandidates
                                    ? "arrow.triangle.2.circlepath" : "arrow.uturn.backward"
                            )
                            .accessibilityHidden(true)
                        }
                        Text(snapshot.hasRemainingCandidates ? "换一批今日推荐" : "重置今日批次")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 46)
                    .background(cardBackgroundColor, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(
                            Color(.separator).opacity(isIncreased ? 0.5 : 0.22),
                            lineWidth: isIncreased ? 1 : 0.5)
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(DailyPicksTactileButtonStyle())
                .disabled(isBusy)
                .accessibilityIdentifier("dailyPicks.footer.action")
            }

            Text(
                isViewingArchive
                    ? "当前展示 \(DailyPicksDayKey.displayTitle(for: snapshot.generatedAt)) 往期本机归档 · 最近保留 7 天日报"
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
    let cardBackgroundColor: Color
    let buttonTintColor: Color
    let action: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(buttonTitle, action: action)
                .buttonStyle(.borderedProminent)
                .tint(buttonTintColor)
                .frame(minHeight: DailyPicksPresentationPolicy.minimumTapTargetHeight)
                .padding(.top, 4)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity)
        .modifier(DailyPicksCardSurfaceModifier(backgroundColor: cardBackgroundColor, cornerRadius: 18))
    }
}

private struct DailyPicksPoolSearchBar: View {
    @Binding var query: String
    let poolCount: Int
    let cardBackgroundColor: Color
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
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
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(
                                minWidth: DailyPicksPresentationPolicy.minimumTapTargetHeight,
                                minHeight: DailyPicksPresentationPolicy.minimumTapTargetHeight
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(DailyPicksTactileButtonStyle())
                    .padding(.trailing, -10)
                    .accessibilityLabel("清空搜索词")
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: DailyPicksPresentationPolicy.minimumTapTargetHeight)
            .modifier(DailyPicksCardSurfaceModifier(backgroundColor: cardBackgroundColor, cornerRadius: 14))

            Button("取消", action: onClose)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 6)
                .frame(minHeight: DailyPicksPresentationPolicy.minimumTapTargetHeight)
                .contentShape(Rectangle())
                .buttonStyle(DailyPicksTactileButtonStyle())
                .accessibilityIdentifier("dailyPicks.search.cancel")
        }
    }
}

private struct DailyPicksNoticeBanner: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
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
        let isIncreased = colorSchemeContrast == .increased
        Button(action: onDismiss) {
            HStack(spacing: 8) {
                Image(systemName: iconName)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityHidden(true)
                Text(notice.message)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: HomeTopBannerPresentationPolicy.minimumHitHeight)
            .background {
                if reduceTransparency {
                    Capsule()
                        .fill(Color(.secondarySystemBackground))
                        .overlay {
                            Capsule().strokeBorder(
                                Color(.separator).opacity(isIncreased ? 0.6 : 0.3),
                                lineWidth: isIncreased ? 1 : 0.5)
                        }
                }
            }
            .modifier(DailyPicksNoticeGlassModifier(isEnabled: !reduceTransparency))
            .contentShape(Capsule())
        }
        .buttonStyle(DailyPicksTactileButtonStyle())
        .accessibilityLabel(notice.message)
        .accessibilityHint("轻点关闭提示")
    }
}

private struct DailyPicksNoticeGlassModifier: ViewModifier {
    let isEnabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content.biliGlassEffect(interactive: true, in: Capsule())
        } else {
            content
        }
    }
}
