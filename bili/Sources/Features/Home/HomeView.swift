import Foundation
import SwiftUI

/// Customizable options shown in the Home top-left switcher menu and selectable as the default launch page.
nonisolated enum HomePageOption: String, CaseIterable, Hashable, Identifiable, Codable, Sendable {
    case recommend
    case dailyPicks
    case popular
    case live
    case portraitStream

    static let defaultOrder: [Self] = [.recommend, .dailyPicks, .popular, .live, .portraitStream]
    static let defaultDefaultPage: Self = .recommend

    var id: String { rawValue }
    var title: String {
        switch self {
        case .recommend: "推荐"
        case .dailyPicks: "每日必看"
        case .popular: "热门"
        case .live: "直播"
        case .portraitStream: "视频流"
        }
    }
    var systemImage: String {
        switch self {
        case .recommend: "wand.and.stars.inverse"
        case .dailyPicks: "sparkles"
        case .popular: "chart.line.uptrend.xyaxis"
        case .live: "dot.radiowaves.left.and.right"
        case .portraitStream: "play.square.stack"
        }
    }
    /// Base inline feed pages that back the Home tab itself; at least one must remain enabled.
    var isBaseFeedPage: Bool { self != .portraitStream }
    var asPageSelection: HomePageSelection? {
        switch self {
        case .recommend: .feed(.recommend)
        case .dailyPicks: .dailyPicks
        case .popular: .feed(.popular)
        case .live: .live
        case .portraitStream: nil
        }
    }

    static func normalizedVisibleOptions(_ rawValues: [String]?) -> [Self] {
        guard let rawValues else { return defaultOrder }
        var seen = Set<Self>()
        var result: [Self] = []
        for raw in rawValues {
            guard let option = Self(rawValue: raw), seen.insert(option).inserted else { continue }
            result.append(option)
        }
        if !result.contains(where: \.isBaseFeedPage) {
            result.insert(.recommend, at: 0)
        }
        return result
    }

    static func normalizedDefaultPage(_ rawValue: String?, visibleOptions: [Self]) -> Self {
        let normalizedVisible = normalizedVisibleOptions(visibleOptions.map(\.rawValue))
        if let rawValue, let option = Self(rawValue: rawValue), normalizedVisible.contains(option) {
            return option
        }
        return normalizedVisible.first(where: \.isBaseFeedPage) ?? normalizedVisible.first ?? defaultDefaultPage
    }

    static func fallbackBaseFeedPage(for visibleOptions: [Self], defaultPage: Self) -> HomePageSelection {
        if visibleOptions.contains(defaultPage), let selection = defaultPage.asPageSelection {
            return selection
        }
        return visibleOptions.compactMap(\.asPageSelection).first ?? .feed(.recommend)
    }

    static func homeMenuOptions(from visibleOptions: [Self], allowsPortraitStream: Bool) -> [Self] {
        let normalized = normalizedVisibleOptions(visibleOptions.map(\.rawValue))
        return allowsPortraitStream ? normalized : normalized.filter { $0 != .portraitStream }
    }

    init(pageSelection: HomePageSelection) {
        switch pageSelection {
        case .feed(.recommend): self = .recommend
        case .dailyPicks: self = .dailyPicks
        case .feed(.popular): self = .popular
        case .live: self = .live
        }
    }
}

nonisolated enum DefaultPortraitStreamLaunchDecision: Equatable, Sendable {
    case skipAndConsume
    case waitForActiveWindow
    case launchNow
}

nonisolated enum DefaultPortraitStreamLaunchPolicy {
    static func shouldShowColdLaunchCurtain(
        hasLaunchOverride: Bool,
        isPhoneIdiom: Bool,
        defaultPage: HomePageOption,
        visibleOptions: [HomePageOption]
    ) -> Bool {
        guard !hasLaunchOverride, isPhoneIdiom else { return false }
        return defaultPage == .portraitStream && visibleOptions.contains(.portraitStream)
    }

    static func decision(
        didConsume: Bool,
        hasLaunchOverride: Bool,
        isOnHomeRoot: Bool,
        defaultPage: HomePageOption,
        visibleOptions: [HomePageOption],
        isSceneActive: Bool,
        hasForegroundKeyWindow: Bool
    ) -> DefaultPortraitStreamLaunchDecision {
        guard !didConsume else { return .skipAndConsume }
        guard !hasLaunchOverride,
            defaultPage == .portraitStream,
            visibleOptions.contains(.portraitStream)
        else { return .skipAndConsume }
        guard isOnHomeRoot else { return .skipAndConsume }
        guard isSceneActive, hasForegroundKeyWindow else { return .waitForActiveWindow }
        return .launchNow
    }
}

nonisolated enum RootDefaultPortraitStreamTabPolicy {
    /// When Home is the first root tab and its default page is set to 「视频流」 on iPhone, hide the bottom TabBar
    /// across all root pages and surface all root pages in the unified top-left switcher menu.
    static func hidesRootTabBar(
        storedVisibleTabs: [AppTab] = AppTab.defaultVisibleTabs,
        defaultHomePage: HomePageOption,
        visibleHomeOptions: [HomePageOption],
        isPhoneIdiom: Bool
    ) -> Bool {
        isPhoneIdiom
            && AppTab.normalizedVisibleTabs(storedVisibleTabs).first == .home
            && defaultHomePage == .portraitStream
            && visibleHomeOptions.contains(.portraitStream)
    }

    static func effectiveVisibleRootTabs(
        storedVisibleTabs: [AppTab],
        defaultHomePage: HomePageOption,
        visibleHomeOptions: [HomePageOption],
        isPhoneIdiom: Bool
    ) -> [AppTab] {
        if hidesRootTabBar(
            storedVisibleTabs: storedVisibleTabs,
            defaultHomePage: defaultHomePage, visibleHomeOptions: visibleHomeOptions, isPhoneIdiom: isPhoneIdiom)
        {
            return [.home]
        }
        return storedVisibleTabs
    }

    /// The visible root tab slot that hosts hidden root pages opened from the top-left switcher menu.
    static func hiddenPageHostTab(in displayedTabs: [AppTab]) -> AppTab {
        if displayedTabs.contains(.home) { return .home }
        return displayedTabs.first ?? .home
    }

    /// Root pages displayed in the top-left switcher menu (all default hidden root pages plus any extra
    /// tabs the user previously enabled on the bottom TabBar when suppressed).
    static func menuRootPages(storedVisibleTabs: [AppTab], effectiveVisibleTabs: [AppTab]) -> [AppTab] {
        var result = AppTab.hiddenDefaultRootPages(visibleTabs: effectiveVisibleTabs)
        if effectiveVisibleTabs == [.home] {
            for tab in AppTab.normalizedVisibleTabs(storedVisibleTabs)
            where tab.canHideFromRootTabBar && !effectiveVisibleTabs.contains(tab) && !result.contains(tab) {
                if let mineIndex = result.firstIndex(of: .mine) {
                    result.insert(tab, at: mineIndex)
                } else {
                    result.append(tab)
                }
            }
        }
        return result
    }

    /// Pages listed inside `RootHiddenPageTitleSwitcherMenu` (non-home pages plus `.home` when represented via Home options).
    static func switcherPages(hostTab: AppTab, hiddenPages: [AppTab]) -> [AppTab] {
        var result: [AppTab] = []
        if hostTab == .home || hiddenPages.contains(.home) {
            result.append(.home)
        }
        if hostTab != .home {
            result.append(hostTab)
        }
        for page in hiddenPages where !result.contains(page) {
            result.append(page)
        }
        return result
    }

    /// Non-home root pages listed below Home options inside `HomeTitleSwitcherMenu` and `PortraitFeedHomeSwitcherMenu`.
    static func homeMenuRootPages(hostTab: AppTab, hiddenPages: [AppTab]) -> [AppTab] {
        var result: [AppTab] = []
        if hostTab != .home {
            result.append(hostTab)
        }
        for page in hiddenPages where page != .home && !result.contains(page) {
            result.append(page)
        }
        return result
    }
}

nonisolated enum HomePageSelection: Equatable {
    case feed(HomeFeedMode)
    case dailyPicks
    case live
    static var menuOrder: [Self] { [.feed(.recommend), .dailyPicks, .feed(.popular), .live] }
    var title: String {
        switch self {
        case .feed(let mode): mode.title
        case .dailyPicks: "每日必看"
        case .live: "直播"
        }
    }
    var menuSystemImage: String {
        switch self {
        case .feed(let mode): mode.systemImage
        case .dailyPicks: "sparkles"
        case .live: "dot.radiowaves.left.and.right"
        }
    }
    var toolbarSystemImage: String {
        switch self {
        case .feed(.recommend): "square.grid.2x2"
        case .dailyPicks: "sparkles"
        case .feed(.popular): "chart.line.uptrend.xyaxis"
        case .live: "dot.radiowaves.left.and.right"
        }
    }
}

nonisolated enum HomeTopBannerPresentationPolicy {
    static let minimumHitHeight: CGFloat = 44
    static func autoDismissSeconds(canUndo: Bool, isAssistiveTechnologyRunning: Bool) -> Double {
        if isAssistiveTechnologyRunning { return 7.0 }
        return canUndo ? 4.5 : 3.2
    }
}

nonisolated enum HomeFeedMode: String, CaseIterable, Hashable, Identifiable, Sendable {
    case recommend, popular
    var id: String { rawValue }
    var title: String { self == .recommend ? "推荐" : "热门" }
    var systemImage: String { self == .recommend ? "wand.and.stars.inverse" : "chart.line.uptrend.xyaxis" }
    func requiresRefreshAfterSwitch(from previousMode: HomeFeedMode, restoredContent: Bool) -> Bool {
        !(previousMode == .popular && self == .recommend && restoredContent)
    }
}

struct HomeFeedLaunchConfiguration {
    let autoOpenDetail: Bool
    let startVideo: VideoItem?
    let onVideoSelect: ((VideoItem) -> Void)?
    /// Card taps only: lets the root honor the home video playback mode for the current feed (Issue #78).
    /// Startup auto-open keeps `onVideoSelect`.
    var onFeedVideoSelect: ((VideoItem, HomeFeedMode) -> Void)? = nil
    /// Opens the dedicated 「视频流」 vertical swipe-feed mode from the Home switcher menu.
    var onOpenPortraitStream: (() -> Void)? = nil
}

@MainActor final class HomeFeedModeSwitcher {
    private var switchTask: Task<Void, Never>?
    var didAutoOpenDetail = false
    func switchMode(
        _ mode: HomeFeedMode, viewModel: HomeViewModel, scrollActions: HomeFeedScrollActions,
        nativeRefreshActionStore: HomeNativeRefreshActionStore
    ) {
        guard viewModel.mode != mode else { return }
        switchTask?.cancel()
        scrollActions.requestScrollToTop(animated: false)
        let nativeRefreshAction = nativeRefreshActionStore.action
        switchTask = Task { @MainActor in await viewModel.switchMode(mode, using: nativeRefreshAction) }
    }
    func openDetail(for video: VideoItem, onVideoSelect: ((VideoItem) -> Void)?, appendDetailPath: (VideoItem) -> Void)
    { if let onVideoSelect { onVideoSelect(video) } else { appendDetailPath(video) } }
    func openFirstDetailIfNeeded(
        launch: HomeFeedLaunchConfiguration, detailPathIsEmpty: Bool, videos: [VideoItem],
        appendDetailPath: (VideoItem) -> Void
    ) {
        guard launch.autoOpenDetail, !didAutoOpenDetail, detailPathIsEmpty,
            let video = launch.startVideo ?? videos.first
        else { return }
        didAutoOpenDetail = true
        openDetail(for: video, onVideoSelect: launch.onVideoSelect, appendDetailPath: appendDetailPath)
    }
    deinit { switchTask?.cancel() }
}

@MainActor struct HomeFeedScreenActionStore {
    let preload = HomeFeedPreloadActions()
    let mode = HomeFeedModeSwitcher()
    let scroll = HomeFeedScrollActions()
    let nativeRefresh = HomeNativeRefreshActionStore()
}

struct HomeView: View {
    @Environment(\.homeTopBarActions) private var topBarActions
    @Environment(\.visibleRootTabs) private var visibleRootTabs
    @Environment(\.hiddenRootMenuPages) private var hiddenRootMenuPages
    @Environment(\.visibleHomePageOptions) private var visibleHomePageOptions
    @Environment(\.defaultHomePageOption) private var defaultHomePageOption
    @Environment(\.usesDuoVerticalBar) private var usesDuoVerticalBar
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoUnfoldedInnerDisplay
    let launchConfiguration: HomeFeedLaunchConfiguration
    let actionStore: HomeFeedScreenActionStore
    @ObservedObject private var viewModel: HomeViewModel
    @Binding var detailPath: NavigationPath
    @Binding var pageSelection: HomePageSelection
    @State private var titleState = FeedChromeTitleState()
    @StateObject private var liveFeedHolder = LiveViewModelHolder()
    @StateObject private var dailyPicksHolder = DailyPicksViewModelHolder()
    init(
        viewModel: HomeViewModel, detailPath: Binding<NavigationPath>, pageSelection: Binding<HomePageSelection>,
        actionStore: HomeFeedScreenActionStore, launchConfiguration: HomeFeedLaunchConfiguration
    ) {
        self.viewModel = viewModel
        _detailPath = detailPath
        _pageSelection = pageSelection
        self.actionStore = actionStore
        self.launchConfiguration = launchConfiguration
    }
    var body: some View {
        let activeSelection: HomePageSelection =
            switch pageSelection {
            case .live: .live
            case .dailyPicks: .dailyPicks
            case .feed: .feed(viewModel.mode)
            }
        let hiddenTabs = hiddenRootMenuPages ?? AppTab.hiddenDefaultRootPages(visibleTabs: visibleRootTabs)
        let usesDuoVerticalInnerOverlay = HomeTopBarLayoutPolicy.usesDuoVerticalInnerOverlayPageSwitcher(
            isDuoUnfoldedInnerDisplay: isDuoUnfoldedInnerDisplay, usesDuoVerticalBar: usesDuoVerticalBar)
        let duoOverlayMenuOptions = HomePageOption.homeMenuOptions(
            from: visibleHomePageOptions, allowsPortraitStream: launchConfiguration.onOpenPortraitStream != nil)
        Group {
            switch pageSelection {
            case .live:
                LiveFeedScreenContent(holder: liveFeedHolder)
            case .dailyPicks:
                DailyPicksScreenContent(
                    holder: dailyPicksHolder, detailPath: $detailPath, actionStore: actionStore,
                    launchConfiguration: launchConfiguration)
            case .feed:
                HomeFeedScreenContent(
                    viewModel: viewModel, detailPath: $detailPath, actionStore: actionStore,
                    launchConfiguration: launchConfiguration)
            }
        }.environment(\.feedChromeTitleState, titleState).contentMargins(.top, 12, for: .scrollContent)
            .safeAreaPadding(
                .top,
                (usesDuoVerticalBar && !usesDuoVerticalInnerOverlay)
                    ? RootFloatingFeedTitleLayout.inlineTopSafeAreaPadding : 0
            )
            .safeAreaBar(edge: .top, spacing: 0) {
                if usesDuoVerticalInnerOverlay {
                    ZStack {
                        HStack {
                            HomeTopBarProfileToolbarButton(actions: topBarActions, usesVerticalBar: false)
                                .frame(
                                    width: HomeTopBarAvatarLayoutPolicy.glassDiameter,
                                    height: HomeTopBarAvatarLayoutPolicy.glassDiameter)
                                .biliGlassEffect(interactive: true, in: Circle())
                            Spacer()
                        }
                        .padding(.leading, AdaptiveLayoutPolicy.expandedHorizontalInset)
                        if duoOverlayMenuOptions.count > 1 {
                            HomePadPageSwitcherToolbarControl(
                                selection: activeSelection, menuOptions: duoOverlayMenuOptions,
                                wrapsInGlassCapsule: true,
                                onSelect: selectPage,
                                onOpenPortraitStream: launchConfiguration.onOpenPortraitStream)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: HomeTopBarAvatarLayoutPolicy.glassDiameter)
                    .padding(.top, 4)
                    .padding(.bottom, 4)
                }
            }
            .overlay(alignment: .topLeading) {
                if usesDuoVerticalBar && !usesDuoVerticalInnerOverlay {
                    HomeTitleSwitcherMenu(
                        selection: activeSelection, titleState: titleState, hiddenTabs: hiddenTabs,
                        visibleOptions: visibleHomePageOptions,
                        onSelect: selectPage, onOpenPortraitStream: launchConfiguration.onOpenPortraitStream,
                        onOpenRootPage: topBarActions.onOpenRootPage
                    )
                    .padding(.leading, AdaptiveLayoutPolicy.compactHorizontalInset)
                }
            }.toolbar {
                HomeTopBar(
                    selection: activeSelection, titleState: titleState,
                    hiddenTabs: hiddenTabs, visibleOptions: visibleHomePageOptions,
                    actions: topBarActions, liveViewModel: pageSelection == .live ? liveFeedHolder.viewModel : nil,
                    dailyPicksViewModel: pageSelection == .dailyPicks ? dailyPicksHolder.viewModel : nil,
                    usesDuoVerticalBar: usesDuoVerticalBar,
                    isDuoUnfoldedInnerDisplay: isDuoUnfoldedInnerDisplay,
                    onRefreshLive: { Task { await liveFeedHolder.refresh() } }, onSelect: selectPage,
                    onOpenPortraitStream: launchConfiguration.onOpenPortraitStream)
            }.toolbarVisibility(.visible, for: .navigationBar).onChange(of: pageSelection) { _, _ in titleState.reset()
            }.onChange(of: visibleHomePageOptions) { _, nextOptions in
                let allowedSelections = nextOptions.compactMap(\.asPageSelection)
                if !allowedSelections.contains(activeSelection) {
                    selectPage(HomePageOption.fallbackBaseFeedPage(for: nextOptions, defaultPage: defaultHomePageOption))
                }
            }
    }
    private func selectPage(_ selection: HomePageSelection) {
        pageSelection = selection
        if case .feed(let mode) = selection {
            actionStore.mode.switchMode(
                mode, viewModel: viewModel, scrollActions: actionStore.scroll,
                nativeRefreshActionStore: actionStore.nativeRefresh)
        }
    }
}

struct HomeFeedScreenContent: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.restrictsHomeFeedLayoutToAdaptiveGrid) private var restrictsHomeFeedLayoutToAdaptiveGrid
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
    @Environment(\.padGridColumnDensity) private var padGridColumnDensity
    @StateObject private var runtimeSettings = HomeRuntimeSettingsStore()
    @ObservedObject var viewModel: HomeViewModel
    @Binding var detailPath: NavigationPath
    let actionStore: HomeFeedScreenActionStore
    let launchConfiguration: HomeFeedLaunchConfiguration
    private var effectiveLayout: HomeFeedLayout {
        let base = AdaptiveLayoutPolicy.effectiveHomeFeedLayout(
            runtimeSettings.homeFeedLayout, restrictsToAdaptiveGrid: restrictsHomeFeedLayoutToAdaptiveGrid)
        guard dynamicTypeSize.isAccessibilitySize else { return base }
        switch base {
        case .doubleColumn, .borderedDoubleColumn: return .singleColumn
        case .singleColumn, .borderedSingleColumn: return base
        }
    }
    private var preloadContext: HomeFeedPreloadContext {
        HomeFeedPreloadContext.current(from: dependencies)
    }
    private var contentActions: HomeFeedContentActions {
        let dependencies = self.dependencies
        let feedVideoSelect: ((VideoItem) -> Void)? = launchConfiguration.onFeedVideoSelect.map { select in
            { [viewModel, actionStore, dependencies] video in
                actionStore.preload.pauseVisiblePreload()
                actionStore.preload.beginPressedPreloadIfNeeded(
                    for: video, context: HomeFeedPreloadContext.current(from: dependencies),
                    startsStandbyPrewarm: false)
                viewModel.recordRecommendClick(video)
                select(video, viewModel.mode)
            }
        }
        return HomeFeedContentActions(
            onVideoSelect: feedVideoSelect ?? launchConfiguration.onVideoSelect,
            onVideoTap: { video in
                actionStore.preload.pauseVisiblePreload()
                actionStore.preload.beginPressedPreloadIfNeeded(
                    for: video, context: HomeFeedPreloadContext.current(from: dependencies),
                    startsStandbyPrewarm: false)
                viewModel.recordRecommendClick(video)
                actionStore.mode.openDetail(
                    for: video, onVideoSelect: launchConfiguration.onVideoSelect,
                    appendDetailPath: { detailPath.append($0) })
            }, onVideoPress: { video in
                actionStore.preload.beginPressedPreloadIfNeeded(
                    for: video, context: HomeFeedPreloadContext.current(from: dependencies))
            },
            onCardAppear: { video, index in
                viewModel.recordRecommendExposure(video, index: index)
                viewModel.scheduleImageLookahead(visibleIndex: index)
                actionStore.preload.recordVisibleCard(
                    video, index: index, allVideos: viewModel.videos,
                    context: HomeFeedPreloadContext.current(from: dependencies))
            }, onCardDisappear: { video in actionStore.preload.recordCardDisappearance(video) },
            onLoadMore: { video in await viewModel.loadMoreIfNeeded(current: video) },
            onRetryLoadMore: { await viewModel.retryLoadMore() },
            onRefreshFromLastSeenMarker: { actionStore.scroll.requestProgrammaticRefresh() },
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
                }),
            recommendationFeedback: HomeRecommendationFeedbackPolicy.isAvailable(mode: viewModel.mode)
                ? HomeRecommendationFeedbackActions(
                    canSubmit: viewModel.canSubmitRecommendationFeedback,
                    canSynchronizeBlock: viewModel.canSynchronizeRecommendationBlock,
                    isBusy: viewModel.isSubmittingRecommendationFeedback,
                    submit: viewModel.performRecommendationFeedback, block: viewModel.blockRecommendationUP,
                    submitFallbackDislike: viewModel.performFallbackVideoDislike,
                    hideLocally: viewModel.hideRecommendationLocally) : nil)
    }
    var body: some View {
        let layout = effectiveLayout
        HomeFeedNativeCollectionViewHost(
            viewModel: viewModel,
            scrollActions: actionStore.scroll,
            layout: layout,
            coverAspectRatio: videoCoverAspectRatio,
            padGridColumnDensity: padGridColumnDensity,
            actions: contentActions
        )
        .ignoresSafeArea()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .duoCoverFullWidthContainer()
        .background(layout.homeFeedBackground)
        .toolbarBackground(.hidden, for: .navigationBar)
        .overlay(alignment: .top) { topBannerOverlay }
        .task {
            runtimeSettings.bind(dependencies.libraryStore)
            await viewModel.loadInitial()
            actionStore.mode.openFirstDetailIfNeeded(
                launch: launchConfiguration, detailPathIsEmpty: detailPath.isEmpty, videos: viewModel.videos,
                appendDetailPath: { detailPath.append($0) })
        }
        .onChange(of: viewModel.videos.first?.id) { _, _ in
            actionStore.mode.openFirstDetailIfNeeded(
                launch: launchConfiguration, detailPathIsEmpty: detailPath.isEmpty, videos: viewModel.videos,
                appendDetailPath: { detailPath.append($0) })
        }
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            StageOneBaselineMetricsStore.shared.markHomeFirstInteractive()
            actionStore.preload.resumeVisiblePreloadIfNeeded(context: preloadContext)
        }
    }
    private var topBannerOverlay: some View {
        let bannerTransition: AnyTransition =
            reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity)
        return Group {
            if let notice = viewModel.recommendationFeedbackNotice {
                HomeRecommendationFeedbackNoticeView(
                    notice: notice, isUndoing: viewModel.isSubmittingRecommendationFeedback,
                    onUndo: viewModel.canUndoRecommendationFeedback
                        ? { Task { await viewModel.undoLastRecommendationFeedback() } } : nil,
                    onDismiss: {
                        Haptics.light()
                        viewModel.clearRecommendationFeedbackNotice()
                    }
                ).transition(bannerTransition).accessibilityIdentifier(
                    "home.recommendation.feedbackMessage")
            } else if viewModel.pendingColdStartFreshCount > 0 {
                Button {
                    Haptics.light()
                    viewModel.applyPendingColdStartFreshVideos()
                    actionStore.scroll.requestScrollToTop(animated: !reduceMotion)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up").font(.caption.weight(.bold)).foregroundStyle(.primary)
                            .accessibilityHidden(true)
                        Text("有 \(viewModel.pendingColdStartFreshCount) 条新推荐")
                            .font(.subheadline.weight(.semibold)).monospacedDigit()
                    }.foregroundStyle(.primary).padding(.horizontal, 16)
                        .frame(minHeight: HomeTopBannerPresentationPolicy.minimumHitHeight)
                        .biliGlassEffect(interactive: true, in: Capsule())
                        .contentShape(Capsule())
                }.buttonStyle(.plain).padding(.top, 10).transition(bannerTransition)
                    .accessibilityIdentifier("home.coldStart.freshFeedBanner")
            }
        }.animation(reduceMotion ? nil : .smooth(duration: 0.24), value: viewModel.recommendationFeedbackNotice)
            .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: viewModel.pendingColdStartFreshCount > 0)
            .onChange(of: viewModel.pendingColdStartFreshCount) { oldCount, newCount in
                if oldCount == 0, newCount > 0 {
                    AccessibilityNotification.Announcement("有 \(newCount) 条新推荐，可轻点查看").post()
                }
            }
            .task(id: viewModel.recommendationFeedbackNotice) {
                guard let notice = viewModel.recommendationFeedbackNotice else { return }
                AccessibilityNotification.Announcement(notice.message).post()
                let isAssistive = UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
                let delaySeconds = HomeTopBannerPresentationPolicy.autoDismissSeconds(
                    canUndo: viewModel.canUndoRecommendationFeedback, isAssistiveTechnologyRunning: isAssistive)
                try? await Task.sleep(for: .seconds(delaySeconds))
                if !Task.isCancelled {
                    viewModel.clearRecommendationFeedbackNotice()
                }
            }
    }
}

enum HomeRecommendationFeedbackNotice: Equatable {
    case success(String)
    case failure(String)
    var message: String {
        switch self {
        case .success(let message), .failure(let message): message
        }
    }
}

struct HomeRecommendationFeedbackNoticeView: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    let notice: HomeRecommendationFeedbackNotice
    var isUndoing = false
    var onUndo: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil
    private var forcesOpaqueSurface: Bool { colorSchemeContrast == .increased || reduceTransparency }
    var body: some View {
        Group {
            switch notice {
            case .success(let message):
                HStack(spacing: 10) {
                    Button {
                        onDismiss?()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill").font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary).accessibilityHidden(true)
                            Text(message).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                            if onUndo == nil {
                                Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                        }.frame(minHeight: HomeTopBannerPresentationPolicy.minimumHitHeight).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if let onUndo {
                        Divider().frame(height: 16)
                        Button(action: onUndo) {
                            Text("撤销").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                .padding(.horizontal, 12).frame(minHeight: 36).background(
                                    Color(.tertiarySystemFill), in: Capsule()
                                ).padding(.vertical, 4).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(isUndoing).accessibilityIdentifier("home.recommendation.undo")
                    }
                }.padding(.leading, 14).padding(.trailing, onUndo == nil ? 14 : 6)
                    .frame(minHeight: HomeTopBannerPresentationPolicy.minimumHitHeight)
                    .background {
                        if forcesOpaqueSurface {
                            Capsule().fill(Color(.secondarySystemGroupedBackground))
                        }
                    }
                    .biliGlassEffect(interactive: true, in: Capsule())
                    .overlay {
                        if forcesOpaqueSurface {
                            Capsule().strokeBorder(Color(.separator).opacity(0.5), lineWidth: 1)
                        }
                    }
                    .accessibilityElement(children: .contain).accessibilityLabel(message)
                    .accessibilityAction(named: Text("关闭提示")) { onDismiss?() }
            case .failure(let message):
                Button {
                    onDismiss?()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange).accessibilityHidden(true)
                        Text(message).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                        Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }.padding(.horizontal, 14).padding(.vertical, 10)
                        .frame(minHeight: HomeTopBannerPresentationPolicy.minimumHitHeight)
                        .background {
                            if forcesOpaqueSurface {
                                Capsule().fill(Color(.secondarySystemGroupedBackground))
                            }
                        }
                        .biliGlassEffect(interactive: true, in: Capsule())
                        .overlay {
                            if forcesOpaqueSurface {
                                Capsule().strokeBorder(Color(.separator).opacity(0.5), lineWidth: 1)
                            }
                        }
                        .contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityLabel(message).accessibilityHint("轻点关闭提示")
                    .accessibilityAction(named: Text("关闭提示")) { onDismiss?() }
            }
        }.padding(.top, 10).padding(.horizontal, 16)
    }
}
