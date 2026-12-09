import Foundation
import SwiftUI

nonisolated private struct RootDisplayLayoutTraits: Equatable, Sendable {
    let isDuoUnfoldedInnerDisplay, isDuoFoldedCoverDisplay, isDuoVerticalBarSupported,
        restrictsHomeFeedLayoutToAdaptiveGrid, isLandscape: Bool
}

struct RootTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var systemColorScheme
    @State private var usesVideoStatusBarContrast = false
    @State private var hidesPlaybackStatusBar = false
    @State private var videoContentColorScheme: ColorScheme?
    @State private var isDuoInnerFullscreenActive = RootTabView.initialDuoDisplayState().isInner
    @State private var isDuoFoldedCoverActive = RootTabView.initialDuoDisplayState().isCover
    @State private var isDuoVerticalBarSupported = RootTabView.initialDuoDisplayState().isVerticalBarSupported
    @State private var restrictsHomeFeedLayoutToAdaptiveGrid = UIDevice.current.userInterfaceIdiom == .pad
    @EnvironmentObject var dependencies: AppDependencies
    @StateObject var runtimeSettings = RootRuntimeSettingsStore()
    @StateObject var homeViewModelHolder = RootHomeViewModelHolder()
    @StateObject var mineViewModelHolder = MineViewModelHolder()
    @StateObject var searchViewModelHolder = SearchViewModelHolder()
    @StateObject var searchBottomAccessoryStore = SearchBottomAccessoryStore()
    @State var hostedRootTabs: [AppTab]?
    @State var openedHiddenRootPage = false
    @State var selectedTab = Self.initialTab == .live ? .home : Self.initialTab.appTab
    @State var showsHomeLiveFeed = Self.initialTab == .live
    @State var rootTabScrollRequests: [AppTab: RootTabScrollRequest] = [:]
    @State var homeNavigationPath = NavigationPath()
    @State var searchNavigationPath = NavigationPath()
    @State var dynamicNavigationPath = NavigationPath()
    @State var favoritesNavigationPath = NavigationPath()
    @State var messagesNavigationPath = NavigationPath()
    @State var watchLaterNavigationPath = NavigationPath()
    @State var historyNavigationPath = NavigationPath()
    @State var liveNavigationPath = NavigationPath()
    @State var mineNavigationPath = NavigationPath()
    @State var rootSearchQueryBuffer = ""
    @State var rootSearchActivationRequestID = 0
    @FocusState private var isRootSearchFocused: Bool
    @State var mineSearchQuery = ""
    @FocusState var isMineSearchFocused: Bool
    @State var homeActionStore = HomeFeedScreenActionStore()
    @State var didConsumeStartupVideo = false
    @State var didConsumeStartupLiveRoom = false
    @State var didConsumeStartupUploader = false
    @State var inAppBrowserItem: InAppBrowserItem?
    @State var recentPlaybackPreloadGate = RecentPlaybackPreloadGate()
    let shouldStartDetail = ProcessInfo.processInfo.arguments.contains("--start-detail")
    let startBVID = Self.argumentValue(after: "--start-bvid")
    let startLiveRoomID = Self.argumentInt(after: "--start-live-room")
    let startUploaderMID = Self.argumentInt(after: "--start-uploader-mid")
    private static func initialDuoDisplayState() -> (isInner: Bool, isCover: Bool, isVerticalBarSupported: Bool) {
        let window = UIApplication.shared.playbackDetailForegroundKeyWindow
        let size =
            window?.bounds.size
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen.bounds.size
            ?? .zero
        let idiom = window?.traitCollection.userInterfaceIdiom ?? UIDevice.current.userInterfaceIdiom
        let isInner = AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(containerSize: size, userInterfaceIdiom: idiom)
        let isCover = !isInner && AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(containerSize: size, userInterfaceIdiom: idiom)
        let isVerticalBarSupported = AdaptiveLayoutPolicy.supportsDuoNativeVerticalBar(
            containerSize: size, userInterfaceIdiom: idiom)
        return (isInner, isCover, isVerticalBarSupported)
    }
    var body: some View {
        let rootSettings = runtimeSettings.currentSnapshot(fallback: dependencies.libraryStore)
        let resolvedContentScheme =
            rootSettings.appearanceMode.preferredColorScheme ?? videoContentColorScheme ?? systemColorScheme
        let disablesDuoVerticalBar =
            (isDuoInnerFullscreenActive || isDuoFoldedCoverActive)
            ? rootSettings.duoBarAxis.disablesVerticalBar : false
        let hidesGlobalStatusBar = AdaptiveLayoutPolicy.shouldHideRootBrowsingStatusBar(
            isDuoInnerDisplay: isDuoInnerFullscreenActive, hidesPlaybackStatusBar: hidesPlaybackStatusBar)
        let hidesGlobalHomeIndicator = AdaptiveLayoutPolicy.shouldHideRootBrowsingHomeIndicator(
            hidesPlaybackStatusBar: hidesPlaybackStatusBar)
        return rootTabBar.onGeometryChange(for: RootDisplayLayoutTraits.self) { proxy in
            let idiom = UIDevice.current.userInterfaceIdiom
            let window = UIApplication.shared.playbackDetailForegroundKeyWindow
            let isDuoUnfolded =
                AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(containerSize: proxy.size, userInterfaceIdiom: idiom)
                || (window.map {
                    AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                        containerSize: $0.bounds.size, userInterfaceIdiom: $0.traitCollection.userInterfaceIdiom)
                } ?? false)
            let isDuoFolded =
                !isDuoUnfolded
                && (AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(containerSize: proxy.size, userInterfaceIdiom: idiom)
                    || AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(for: window))
            let restrictsHomeLayout =
                AdaptiveLayoutPolicy.restrictsHomeFeedLayoutToAdaptiveGrid(
                    containerSize: proxy.size, safeAreaInsets: proxy.safeAreaInsets, userInterfaceIdiom: idiom)
                || AdaptiveLayoutPolicy.restrictsHomeFeedLayoutToAdaptiveGrid(for: window)
            let activeSize = (window?.bounds.size).flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil } ?? proxy.size
            let activeIdiom = window?.traitCollection.userInterfaceIdiom ?? idiom
            let supportsVerticalBar = AdaptiveLayoutPolicy.supportsDuoNativeVerticalBar(
                containerSize: activeSize, userInterfaceIdiom: activeIdiom)
            return RootDisplayLayoutTraits(
                isDuoUnfoldedInnerDisplay: isDuoUnfolded, isDuoFoldedCoverDisplay: isDuoFolded,
                isDuoVerticalBarSupported: supportsVerticalBar,
                restrictsHomeFeedLayoutToAdaptiveGrid: restrictsHomeLayout,
                isLandscape: activeSize.width > activeSize.height)
        } action: { nextValue in
            let didChangeDuoDisplayMode = isDuoInnerFullscreenActive != nextValue.isDuoUnfoldedInnerDisplay
            if didChangeDuoDisplayMode { isDuoInnerFullscreenActive = nextValue.isDuoUnfoldedInnerDisplay }
            let didChangeDuoCoverMode = isDuoFoldedCoverActive != nextValue.isDuoFoldedCoverDisplay
            if didChangeDuoCoverMode { isDuoFoldedCoverActive = nextValue.isDuoFoldedCoverDisplay }
            if isDuoVerticalBarSupported != nextValue.isDuoVerticalBarSupported {
                isDuoVerticalBarSupported = nextValue.isDuoVerticalBarSupported
            }
            if restrictsHomeFeedLayoutToAdaptiveGrid != nextValue.restrictsHomeFeedLayoutToAdaptiveGrid {
                restrictsHomeFeedLayoutToAdaptiveGrid = nextValue.restrictsHomeFeedLayoutToAdaptiveGrid
            }
            if didChangeDuoDisplayMode || didChangeDuoCoverMode
                || (!nextValue.isDuoUnfoldedInnerDisplay && nextValue.isLandscape
                    && AppOrientationLock.supportedOrientations == .portrait)
            {
                AppOrientationLock.reconcileDisplayOrientation(
                    in: UIApplication.shared.playbackDetailForegroundKeyWindow?.windowScene)
            }
        }.environment(\.isDuoUnfoldedInnerDisplay, isDuoInnerFullscreenActive).environment(
            \.isDuoFoldedCoverDisplay, isDuoFoldedCoverActive
        ).environment(\.disablesDuoVerticalBar, disablesDuoVerticalBar).environment(
            \.isDuoVerticalBarSupported, isDuoVerticalBarSupported
        ).environment(\.restrictsHomeFeedLayoutToAdaptiveGrid, restrictsHomeFeedLayoutToAdaptiveGrid).adaptiveDuoFullscreenChrome(
            isHidden: disablesDuoVerticalBar, statusBarHidden: hidesGlobalStatusBar,
            persistentOverlaysHidden: hidesGlobalHomeIndicator
        ).background {
            if isDuoInnerFullscreenActive || isDuoFoldedCoverActive || hidesPlaybackStatusBar {
                StatusBarStyleBridge(
                    style: .default, isHidden: hidesGlobalStatusBar, disablesVerticalBar: disablesDuoVerticalBar,
                    hidesHomeIndicator: hidesGlobalHomeIndicator
                ).frame(width: 0, height: 0).allowsHitTesting(false)
            }
        }.environment(\.openVideoAction, openVideo).environment(\.openLiveRoomAction, openLiveRoom).environment(
            \.prewarmVideoRouteAction, beginPlaybackPreload
        ).environment(\.openPgcSeasonRouteAction, openPgcSeasonRoute).environment(
            \.openVideoOwnerRouteAction, openVideoOwnerRoute
        ).environment(\.openAppURLAction, openAppURL).environment(\.appThemeTintColor, rootSettings.appTintColor)
            .environment(\.appThemeTintFillColor, rootSettings.appTintFillColor).environment(
                \.appThemeSoftBadgeTextColor, rootSettings.appSoftBadgeTextColor
            )
            .environment(\.commentBodyCollapseLineLimit, rootSettings.commentBodyCollapseLineLimit).environment(
                \.commentInlineReplyExpandThreshold, rootSettings.commentInlineReplyExpandThreshold
            ).environment(\.videoDetailActionButtonStyle, rootSettings.videoDetailActionButtonStyle).environment(
                \.showsVideoDetailActionCounts, rootSettings.showsVideoDetailActionCounts
            ).environment(
                \.showsVideoCoverDurationBadges, rootSettings.showsVideoCoverDurationBadges
            ).environment(\.showsVideoCoverStats, rootSettings.showsVideoCoverStats).environment(
                \.visibleRootTabs, rootSettings.visibleRootTabs
            ).environment(
                \.openURL,
                OpenURLAction { url in
                    guard AppLinkRouter.canHandle(url) else { return .systemAction }
                    openAppURL(url)
                    return .handled
                }
            ).environment(\.colorScheme, resolvedContentScheme).preferredColorScheme(
                usesVideoStatusBarContrast ? .dark : rootSettings.appearanceMode.preferredColorScheme
            ).onPreferenceChange(VideoDetailStatusBarContrastPreferenceKey.self) { active in
                let resolvedAppearance = runtimeSettings.appearanceMode.preferredColorScheme ?? systemColorScheme
                let effectiveActive =
                    active && resolvedAppearance != .dark && !isDuoInnerFullscreenActive && !isDuoFoldedCoverActive
                guard usesVideoStatusBarContrast != effectiveActive else { return }
                videoContentColorScheme = effectiveActive ? systemColorScheme : nil
                usesVideoStatusBarContrast = effectiveActive
            }.onPreferenceChange(PlaybackDetailStatusBarHiddenPreferenceKey.self) { hidden in
                let effectiveHidden = (isDuoInnerFullscreenActive || isDuoFoldedCoverActive) ? false : hidden
                if hidesPlaybackStatusBar != effectiveHidden { hidesPlaybackStatusBar = effectiveHidden }
            }.onChange(of: systemColorScheme) { _, newScheme in
                if (runtimeSettings.appearanceMode.preferredColorScheme ?? newScheme) == .dark,
                    usesVideoStatusBarContrast
                {
                    videoContentColorScheme = nil
                    usesVideoStatusBarContrast = false
                }
            }.sheet(item: $inAppBrowserItem) { item in
                InAppBrowserView(url: item.url).ignoresSafeArea().presentationSizing(.page)
            }.presentsAppUpdateSheet(updateStore: dependencies.appUpdateStore).environment(
                \.appContentColorScheme,
                runtimeSettings.appearanceMode.preferredColorScheme ?? videoContentColorScheme ?? systemColorScheme
            ).onAppear {
                runtimeSettings.bind(dependencies.libraryStore)
                if AppOrientationLock.supportedOrientations == .portrait {
                    AppOrientationLock.reconcileDisplayOrientation(
                        in: UIApplication.shared.playbackDetailForegroundKeyWindow?.windowScene)
                }
            }.task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                runtimeSettings.bind(dependencies.libraryStore)
                AppIconController.apply(runtimeSettings.appIconPreference)
                PictureInPictureRestoreCoordinator.shared.restoreHandler = {
                    await restoreVideoPlaybackUIForPictureInPicture($0)
                }
                PictureInPictureRestoreCoordinator.shared.restoreLiveRoomHandler = {
                    await restoreLiveRoomPlaybackUIForPictureInPicture($0)
                }
                hostedRootTabs = runtimeSettings.visibleRootTabs
                mineViewModelHolder.configure(
                    api: dependencies.api, sessionStore: dependencies.sessionStore,
                    accountMessageService: dependencies.accountMessageService)
                configureSearchViewModelIfNeeded()
                repairSelectedTabIfNeeded(visibleTabs: runtimeSettings.visibleRootTabs)
                openStartupVideoIfNeeded()
                openStartupLiveRoomIfNeeded()
                openStartupUploaderIfNeeded()
                dependencies.scheduleStartupWorkIfNeeded()
            }.task(id: dependencies.sessionStore.playbackCredentialVersion) { await refreshHomeMessageUnreadIfNeeded() }
            .onChange(of: runtimeSettings.visibleRootTabs) { _, tabs in
                guard activeRootNavigationPathIsEmpty else { return }
                repairSelectedTabIfNeeded(visibleTabs: tabs)
                hostedRootTabs = tabs
            }.onChange(of: activeRootNavigationPathCount) { _, count in
                if count == 0 {
                    repairSelectedTabIfNeeded(visibleTabs: visibleRootTabs)
                    hostedRootTabs = visibleRootTabs
                }
            }.onChange(of: selectedTab) { oldTab, tab in
                if tab != .search { isRootSearchFocused = false }
                if tab != .mine { isMineSearchFocused = false }
                dependencies.libraryStore.syncDynamicFeedLayoutModeOnTabSelectionChange(
                    from: oldTab, to: tab, isDynamicDetailPresented: !dynamicNavigationPath.isEmpty)
            }.onChange(of: rootSearchActivationRequestID) { _, _ in
                if selectedTab == .search, searchNavigationPath.isEmpty { isRootSearchFocused = true }
            }.onChange(of: searchNavigationPath.count) { _, count in if count > 0 { isRootSearchFocused = false } }
            .onChange(of: mineNavigationPath.count) { _, count in if count > 0 { isMineSearchFocused = false } }
            .onChange(of: isRootSearchFocused) { _, isFocused in searchBottomAccessoryStore.isSearchFocused = isFocused
            }.onChange(of: searchViewModelHolder.viewModel?.query) { _, query in rootSearchQueryBuffer = query ?? "" }
            .onChange(of: runtimeSettings.appIconPreference) { _, preference in AppIconController.apply(preference) }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active: Task { await refreshHomeMessageUnreadIfNeeded() }
                case .background: Task { await VideoPreloadCenter.shared.cancelMediaWarmups(clearCache: false) }
                default: break
                }
            }.onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
                cancelMediaWarmupsIfEnvironmentConstrained()
            }.onReceive(NotificationCenter.default.publisher(for: Notification.Name.NSProcessInfoPowerStateDidChange)) {
                _ in cancelMediaWarmupsIfEnvironmentConstrained()
            }.onReceive(NotificationCenter.default.publisher(for: .biliPlaybackNetworkClassDidChange)) { _ in
                cancelMediaWarmupsIfEnvironmentConstrained()
            }
    }
    private var rootTabBar: some View {
        Group {
            if displayedRootTabs == [.home] {
                rootTabSlot(.home)
            } else {
                TabView(selection: tabSelection) {
                    ForEach(displayedRootTabs.filter { $0 != .search }) { tab in
                        if tab == .messages {
                            Tab(tab.title, systemImage: tab.systemImage, value: tab) { rootTabSlot(tab) }.badge(
                                dependencies.sessionStore.isLoggedIn ? mineViewModelHolder.totalUnreadMessageCount : 0)
                        } else {
                            Tab(tab.title, systemImage: tab.systemImage, value: tab) { rootTabSlot(tab) }
                        }
                    }
                    if displayedRootTabs.contains(.search) {
                        Tab(value: AppTab.search, role: .search) {
                            searchRootTabNavigationStack(detailPath: rootNavigationPathBinding(for: .search))
                        }
                    }
                }.tabViewSearchActivation(.searchTabSelection).adaptiveRootTabViewStyle()
            }
        }.toolbarVisibility(visibleRootTabs.count == 1 ? .hidden : .automatic, for: .tabBar).tint(
            runtimeSettings.currentSnapshot(fallback: dependencies.libraryStore).appTintColor
        ).tabBarMinimizeBehavior(runtimeSettings.minimizesTabBarOnScroll ? .onScrollDown : .never)
    }
    private func rootTabSlot(_ tab: AppTab) -> some View {
        let page = tab == .home && isShowingHiddenRootPage ? selectedTab : tab
        return rootTabNavigationStack(
            for: page, detailPath: rootNavigationPathBinding(for: page), showsPageSwitcher: page != tab
        ).id(page)
    }
    private func attachRootDestinations<Content: View>(
        to content: Content, detailPath: Binding<NavigationPath>, usesTransparentPlaybackNavigationBar: Bool,
        navigationBarColorScheme: ColorScheme?, disablesDuoVerticalBar: Bool, hidesGlobalStatusBar: Bool
    ) -> some View {
        content.navigationDestination(for: MineOverlayRoute.self) { route in
            RootMineNavigationDestination(
                route: route, holder: mineViewModelHolder, libraryStore: dependencies.libraryStore,
                sessionStore: dependencies.sessionStore, api: dependencies.api
            ).adaptiveDuoFullscreenChrome(
                isHidden: disablesDuoVerticalBar, statusBarHidden: hidesGlobalStatusBar,
                persistentOverlaysHidden: hidesPlaybackStatusBar
            ).toolbarColorScheme(
                navigationBarColorScheme, for: .navigationBar
            ).navigationHistoryTitle(route.navigationDisplayTitle)
        }.navigationDestination(for: FavoriteFolderRoute.self) { route in
            Group {
                if let viewModel = mineViewModelHolder.viewModel {
                    FavoriteFolderContentPage(folder: route.folder, viewModel: viewModel)
                } else {
                    ProgressView().bottomBarBackButton()
                }
            }.environment(\.isRootTabContent, false).adaptiveDuoFullscreenChrome(
                isHidden: disablesDuoVerticalBar, statusBarHidden: hidesGlobalStatusBar,
                persistentOverlaysHidden: hidesPlaybackStatusBar
            ).toolbarColorScheme(navigationBarColorScheme, for: .navigationBar).navigationHistoryTitle(
                route.folder.displayTitle)
        }.navigationDestination(for: UploaderFavoriteFolderRoute.self) { route in
            UploaderFavoriteFolderContentPage(folder: route.folder).bottomBarBackButton()
                .environment(\.isRootTabContent, false).adaptiveDuoFullscreenChrome(
                    isHidden: disablesDuoVerticalBar, statusBarHidden: hidesGlobalStatusBar,
                    persistentOverlaysHidden: hidesPlaybackStatusBar
                ).toolbarColorScheme(navigationBarColorScheme, for: .navigationBar).navigationHistoryTitle(
                    route.folder.displayTitle)
        }.navigationDestination(for: UploaderSpaceLibraryRoute.self) { route in
            UploaderSpaceLibraryPage(owner: route.owner, kind: route.kind).bottomBarBackButton()
                .environment(\.isRootTabContent, false).adaptiveDuoFullscreenChrome(
                    isHidden: disablesDuoVerticalBar, statusBarHidden: hidesGlobalStatusBar,
                    persistentOverlaysHidden: hidesPlaybackStatusBar
                ).toolbarColorScheme(navigationBarColorScheme, for: .navigationBar).navigationHistoryTitle(
                    route.kind.title)
        }.navigationDestination(for: AccountMessageCenterRoute.self) { route in
            Group {
                if let viewModel = mineViewModelHolder.accountMessageViewModel {
                    route.destinationView(viewModel: viewModel)
                } else {
                    ProgressView().bottomBarBackButton()
                }
            }.environment(\.isRootTabContent, false).adaptiveDuoFullscreenChrome(
                isHidden: disablesDuoVerticalBar, statusBarHidden: hidesGlobalStatusBar,
                persistentOverlaysHidden: hidesPlaybackStatusBar
            ).toolbarColorScheme(navigationBarColorScheme, for: .navigationBar).navigationHistoryTitle(
                route.navigationTitle)
        }.videoDestinations(
            usesTransparentNavigationBar: usesTransparentPlaybackNavigationBar,
            navigationBarColorScheme: navigationBarColorScheme
        ).dynamicDetailDestinations(path: detailPath, api: dependencies.api)
    }
    @ViewBuilder private func rootTabNavigationStack(
        for tab: AppTab, detailPath: Binding<NavigationPath>, showsPageSwitcher: Bool
    ) -> some View {
        let rootSettings = runtimeSettings.currentSnapshot(fallback: dependencies.libraryStore)
        let disablesDuoVerticalBar =
            (isDuoInnerFullscreenActive || isDuoFoldedCoverActive)
            ? rootSettings.duoBarAxis.disablesVerticalBar : false
        let hidesGlobalStatusBar = AdaptiveLayoutPolicy.shouldHideRootBrowsingStatusBar(
            isDuoInnerDisplay: isDuoInnerFullscreenActive, hidesPlaybackStatusBar: hidesPlaybackStatusBar)
        let usesTransparentPlaybackNavigationBar =
            [.home, .mine, .search, .live, .favorites, .messages, .watchLater, .history].contains(tab)
            || (tab == .dynamic
                && (rootSettings.visibleDynamicFeedKinds.count > 1
                    || rootSettings.visibleDynamicFeedLayoutModes.count > 1 || showsPageSwitcher))
        let navigationBarColorScheme =
            rootSettings.appearanceMode.preferredColorScheme ?? videoContentColorScheme ?? systemColorScheme
        NavigationStack(path: detailPath) {
            attachRootDestinations(
                to: rootTabContentWithChrome(for: tab, detailPath: detailPath).adaptiveDuoFullscreenChrome(
                    isHidden: disablesDuoVerticalBar, statusBarHidden: hidesGlobalStatusBar,
                    persistentOverlaysHidden: hidesPlaybackStatusBar
                ).environment(\.rootTabScrollRequest, rootTabScrollRequests[tab]).environment(
                    \.showsHiddenRootPageSwitcher, showsPageSwitcher
                ).environment(
                    \.rootHiddenPageSwitcher,
                    showsPageSwitcher && [.search, .mine].contains(tab)
                        ? RootHiddenPageSwitcher(
                            currentPage: tab, pages: [.home] + hiddenRootPages, onSelect: { selectRootPageFromMenu($0) }
                        ) : nil
                ).scrollEdgeEffectStyle(.soft, for: .top).toolbarBackground(.automatic, for: .navigationBar)
                    .toolbarColorScheme(
                    navigationBarColorScheme, for: .navigationBar
                ).navigationTitle("").navigationHistoryTitle(tab.title).toolbarTitleDisplayMode(.inline).toolbar {
                    if showsPageSwitcher && ![.search, .mine].contains(tab) {
                        ToolbarSpacer(.fixed, placement: .topBarTrailing)
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu("切换页面", systemImage: "line.3.horizontal.decrease") {
                                ForEach([AppTab.home] + hiddenRootPages) { page in
                                    Button {
                                        selectRootPageFromMenu(page)
                                    } label: {
                                        Label(page.title, systemImage: page == tab ? "checkmark" : page.systemImage)
                                    }
                                }
                            }.labelStyle(.iconOnly).tint(.primary).foregroundStyle(.primary)
                                .accessibilityIdentifier("root.hiddenPageSwitcher")
                        }
                    }
                }, detailPath: detailPath, usesTransparentPlaybackNavigationBar: usesTransparentPlaybackNavigationBar,
                navigationBarColorScheme: navigationBarColorScheme, disablesDuoVerticalBar: disablesDuoVerticalBar,
                hidesGlobalStatusBar: hidesGlobalStatusBar)
        }.coordinatesRootTabBarTransitions(
            isDetailPresented: !detailPath.wrappedValue.isEmpty, hidesRootTabBar: visibleRootTabs.count == 1,
            onRootTabTap: selectedTab == tab ? { tabSelection.wrappedValue = showsPageSwitcher ? .home : tab } : nil,
            capturesSelectedTabTap: showsPageSwitcher, isSearchTab: false
        ).navigationHistoryStack(path: detailPath, rootTitle: tab.title).nativeBottomScrollEdgeBlur()
    }
    private func searchRootTabNavigationStack(detailPath: Binding<NavigationPath>) -> some View {
        let rootSettings = runtimeSettings.currentSnapshot(fallback: dependencies.libraryStore)
        let disablesDuoVerticalBar =
            (isDuoInnerFullscreenActive || isDuoFoldedCoverActive)
            ? rootSettings.duoBarAxis.disablesVerticalBar : false
        let hidesGlobalStatusBar = AdaptiveLayoutPolicy.shouldHideRootBrowsingStatusBar(
            isDuoInnerDisplay: isDuoInnerFullscreenActive, hidesPlaybackStatusBar: hidesPlaybackStatusBar)
        let navigationBarColorScheme =
            rootSettings.appearanceMode.preferredColorScheme ?? videoContentColorScheme ?? systemColorScheme
        return NavigationStack(path: detailPath) {
            attachRootDestinations(
                to: SearchView(
                    holder: searchViewModelHolder, accessoryStore: searchBottomAccessoryStore,
                    searchText: rootSearchQueryBinding, isSearchFocused: $isRootSearchFocused,
                    activationRequestID: rootSearchActivationRequestID, usesTabBarSearchIntegration: true,
                    onSubmit: submitRootSearch
                ).environment(\.isRootTabContent, true).adaptiveDuoFullscreenChrome(
                    isHidden: disablesDuoVerticalBar, statusBarHidden: hidesGlobalStatusBar,
                    persistentOverlaysHidden: hidesPlaybackStatusBar
                ).environment(\.rootTabScrollRequest, rootTabScrollRequests[.search]).environment(
                    \.showsHiddenRootPageSwitcher, false
                ).environment(\.rootHiddenPageSwitcher, nil).scrollEdgeEffectStyle(.soft, for: .top)
                    .toolbarBackground(.automatic, for: .navigationBar)
                    .toolbarColorScheme(navigationBarColorScheme, for: .navigationBar).navigationTitle("")
                    .navigationHistoryTitle(AppTab.search.title).toolbarTitleDisplayMode(.inline).searchable(
                        text: rootSearchQueryBinding, prompt: searchViewModelHolder.viewModel?.searchPrompt ?? "搜索"
                    ).searchPresentationToolbarBehavior(.avoidHidingContent).searchFocused($isRootSearchFocused)
                    .onSubmit(of: .search) {
                        isRootSearchFocused = false
                        submitRootSearch()
                    }, detailPath: detailPath, usesTransparentPlaybackNavigationBar: true,
                navigationBarColorScheme: navigationBarColorScheme, disablesDuoVerticalBar: disablesDuoVerticalBar,
                hidesGlobalStatusBar: hidesGlobalStatusBar
            ).coordinatesRootTabBarTransitions(
                isDetailPresented: !detailPath.wrappedValue.isEmpty, hidesRootTabBar: visibleRootTabs.count == 1,
                onRootTabTap: selectedTab == .search ? { tabSelection.wrappedValue = .search } : nil,
                capturesSelectedTabTap: false, isSearchTab: false)
        }.navigationHistoryStack(path: detailPath, rootTitle: AppTab.search.title).nativeBottomScrollEdgeBlur()
    }
    @ViewBuilder private func rootTabContentWithChrome(for tab: AppTab, detailPath: Binding<NavigationPath>)
        -> some View
    {
        Group {
            if tab == .home {
                rootTabContent(for: tab, detailPath: detailPath).environment(
                    \.homeTopBarActions,
                    HomeTopBarActions(
                        accountMessageViewModel: mineViewModelHolder.accountMessageViewModel,
                        onOpenProfile: {
                            if dependencies.sessionStore.isLoggedIn, let user = dependencies.sessionStore.user,
                                let mid = user.mid, mid > 0
                            {
                                openVideoOwnerRoute(VideoOwner(mid: mid, name: user.uname ?? "", face: user.face))
                            } else {
                                openMineOverlayRoute(.accountManagement)
                            }
                        }, onOpenMessages: { openMineOverlayRoute(.accountMessages) },
                        onOpenRootPage: selectRootPageFromMenu))
            } else {
                rootTabContent(for: tab, detailPath: detailPath)
            }
        }.environment(\.isRootTabContent, true)
    }
    @ViewBuilder private func rootTabContent(for tab: AppTab, detailPath: Binding<NavigationPath>) -> some View {
        switch tab {
        case .home:
            if let viewModel = homeViewModelHolder.viewModel {
                HomeView(
                    viewModel: viewModel, detailPath: detailPath, showsLiveFeed: $showsHomeLiveFeed,
                    actionStore: homeActionStore,
                    launchConfiguration: HomeFeedLaunchConfiguration(
                        autoOpenDetail: shouldAutoOpenDetail, startVideo: startBVID.map(Self.seedVideo),
                        onVideoSelect: openVideo))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(.systemBackground))
                    .task {
                        homeViewModelHolder.configure(
                            api: dependencies.api, libraryStore: dependencies.libraryStore,
                            sessionStore: dependencies.sessionStore, initialMode: .recommend)
                    }
            }
        case .dynamic: DynamicView()
        case .favorites: rootAccountLibraryTabContent(kind: .favorites)
        case .messages: rootAccountMessagesTabContent()
        case .watchLater: rootAccountLibraryTabContent(kind: .watchLater)
        case .history: rootAccountLibraryTabContent(kind: .history)
        case .live: LiveView()
        case .mine:
            MineView(
                holder: mineViewModelHolder, searchText: $mineSearchQuery, isSearchFocused: $isMineSearchFocused,
                hasBackButton: !detailPath.wrappedValue.isEmpty, onOpenRoute: openMineOverlayRoute)
        case .search:
            SearchView(
                holder: searchViewModelHolder, accessoryStore: searchBottomAccessoryStore,
                searchText: rootSearchQueryBinding, isSearchFocused: $isRootSearchFocused,
                activationRequestID: rootSearchActivationRequestID,
                usesTabBarSearchIntegration: displayedRootTabs.contains(.search), onSubmit: submitRootSearch)
        }
    }
    @ViewBuilder private func rootAccountLibraryTabContent(kind: AccountLibraryKind) -> some View {
        if let viewModel = mineViewModelHolder.viewModel {
            AccountLibraryListPage(kind: kind, viewModel: viewModel)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(.systemBackground)).task {
                mineViewModelHolder.configure(
                    api: dependencies.api, sessionStore: dependencies.sessionStore,
                    accountMessageService: dependencies.accountMessageService)
            }
        }
    }
    @ViewBuilder private func rootAccountMessagesTabContent() -> some View {
        if let viewModel = mineViewModelHolder.accountMessageViewModel {
            AccountMessageCenterView(viewModel: viewModel)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(.systemBackground)).task {
                mineViewModelHolder.configure(
                    api: dependencies.api, sessionStore: dependencies.sessionStore,
                    accountMessageService: dependencies.accountMessageService)
            }
        }
    }
    private func cancelMediaWarmupsIfEnvironmentConstrained() {
        let environment = PlaybackEnvironment.current
        guard environment.shouldPreferConservativePlayback || environment.isThermallyElevated else { return }
        Task { await VideoPreloadCenter.shared.cancelMediaWarmups(clearCache: false) }
    }
    private var rootSearchQueryBinding: Binding<String> {
        Binding(
            get: { rootSearchQueryBuffer },
            set: { query in
                rootSearchQueryBuffer = query
                guard let viewModel = searchViewModelHolder.viewModel, viewModel.query != query else { return }
                viewModel.query = query
                viewModel.queryChanged()
            })
    }
    private func configureSearchViewModelIfNeeded() {
        searchViewModelHolder.configure(api: dependencies.api)
        guard let viewModel = searchViewModelHolder.viewModel else { return }
        if !rootSearchQueryBuffer.isEmpty, viewModel.query != rootSearchQueryBuffer {
            viewModel.query = rootSearchQueryBuffer
            viewModel.queryChanged()
        } else {
            rootSearchQueryBuffer = viewModel.query
        }
    }
    private func submitRootSearch() {
        guard let viewModel = searchViewModelHolder.viewModel else { return }
        let keyword = viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        isRootSearchFocused = false
        Task { await viewModel.search(keyword) }
    }
    var activeRootNavigationPathIsEmpty: Bool { activeRootNavigationPath.wrappedValue.isEmpty }
    var activeRootNavigationPathCount: Int { activeRootNavigationPath.wrappedValue.count }
    func appendActiveRootRoute<Route: Hashable>(_ route: Route) { activeRootNavigationPath.wrappedValue.append(route) }
    private var activeRootNavigationPath: Binding<NavigationPath> { rootNavigationPathBinding(for: selectedTab) }
    private func rootNavigationPathBinding(for tab: AppTab) -> Binding<NavigationPath> {
        switch tab {
        case .home: $homeNavigationPath
        case .search: $searchNavigationPath
        case .dynamic: $dynamicNavigationPath
        case .favorites: $favoritesNavigationPath
        case .messages: $messagesNavigationPath
        case .watchLater: $watchLaterNavigationPath
        case .history: $historyNavigationPath
        case .live: $liveNavigationPath
        case .mine: $mineNavigationPath
        }
    }
    private func refreshHomeMessageUnreadIfNeeded() async {
        mineViewModelHolder.configure(
            api: dependencies.api, sessionStore: dependencies.sessionStore,
            accountMessageService: dependencies.accountMessageService)
        guard dependencies.sessionStore.isLoggedIn,
            let accountMessageViewModel = mineViewModelHolder.accountMessageViewModel
        else { return }
        await accountMessageViewModel.refreshUnread()
    }
    var shouldAutoOpenDetail: Bool { !didConsumeStartupVideo && shouldStartDetail && startBVID == nil }
    func openStartupVideoIfNeeded() {
        if !didConsumeStartupVideo, let startBVID { openVideo(Self.seedVideo(bvid: startBVID)) }
    }
    func openStartupLiveRoomIfNeeded() {
        guard !didConsumeStartupLiveRoom, let startLiveRoomID else { return }
        didConsumeStartupLiveRoom = true
        DispatchQueue.main.async { openLiveRoomFromLink(Self.seedLiveRoom(roomID: startLiveRoomID)) }
    }
    func openStartupUploaderIfNeeded() {
        guard !didConsumeStartupUploader, let startUploaderMID, startUploaderMID > 0 else { return }
        didConsumeStartupUploader = true
        selectAvailableRootTab(.home)
        DispatchQueue.main.async { openVideoOwnerRoute(Self.seedUploader(mid: startUploaderMID)) }
    }
    func openAppURL(_ url: URL) {
        guard AppLinkRouter.canHandle(url) else { return }
        Task { @MainActor in routeAppLinkDestination(await AppLinkRouter.destination(for: url, api: dependencies.api)) }
    }
    func routeAppLinkDestination(_ destination: AppLinkDestination) {
        switch destination {
        case .video(let video): openVideo(video)
        case .videoComment(let route): openVideoComment(route)
        case .liveRoom(let room): openLiveRoomFromLink(room)
        case .user(let owner): openVideoOwnerRoute(owner)
        case .article(let route): pushRootRoute(route)
        case .browser(let url): inAppBrowserItem = InAppBrowserItem(url: url)
        }
    }
    func openPgcSeasonRoute(_ route: PgcSeasonRoute) { pushRootRoute(route) }
    func openVideoOwnerRoute(_ owner: VideoOwner) { if owner.mid > 0 { pushRootRoute(owner) } }
    private func pushRootRoute<Route: Hashable>(_ route: Route) {
        AppOrientationLock.restorePortrait()
        withAnimation(.smooth(duration: 0.30)) { appendActiveRootRoute(route) }
    }
    func openLiveRoomFromLink(_ room: LiveRoom) {
        AppOrientationLock.restorePortrait()
        SystemMiniPlayerCoordinator.shared.prepareForOpeningLiveRoom(room)
        if !activeRootNavigationPathIsEmpty { ActivePlaybackCoordinator.shared.stopActivePlayback() }
        withAnimation(.smooth(duration: 0.30)) {
            if !showsHomeLiveFeed { showsHomeLiveFeed = true }
            selectAvailableRootTab(.home)
            appendActiveRootRoute(room)
        }
    }
    func openLiveRoom(_ room: LiveRoom) {
        AppOrientationLock.restorePortrait()
        SystemMiniPlayerCoordinator.shared.prepareForOpeningLiveRoom(room)
        if !activeRootNavigationPathIsEmpty { ActivePlaybackCoordinator.shared.stopActivePlayback() }
        withAnimation(.smooth(duration: 0.30)) { appendActiveRootRoute(room) }
    }
    func openMineOverlayRoute(_ route: MineOverlayRoute) {
        withAnimation(.smooth(duration: 0.30)) { appendActiveRootRoute(route) }
    }
    func openVideo(_ video: VideoItem) { openVideoPayload(video: video, route: video, traceSource: "openVideo") }
    func openVideoComment(_ route: VideoCommentRoute) {
        openVideoPayload(video: route.video, route: route, traceSource: "openVideoComment")
    }
    private func openVideoPayload<Route: Hashable>(video: VideoItem, route: Route, traceSource: String) {
        AppOrientationLock.restorePortrait()
        SystemMiniPlayerCoordinator.shared.prepareForOpeningVideo(video)
        PlayerMetricsLog.record(.routeOpen, metricsID: video.bvid, title: video.title)
        if dependencies.libraryStore.videoDetailNavigationLatencyDiagnosticsEnabled {
            PlaybackDetailPerformanceMonitor.shared.beginNavigation(
                to: .video(video),
                detail: "source=\(traceSource) \(VideoDetailFormalPerformancePolicy.navigationTraceDetail)")
        }
        if !SystemMiniPlayerCoordinator.shared.hasRetainedSession(for: video) { beginPlaybackPreload(for: video) }
        if !activeRootNavigationPathIsEmpty { ActivePlaybackCoordinator.shared.pauseActivePlaybackForNavigation() }
        let opensFromStartup = shouldStartDetail && !didConsumeStartupVideo
        let push = {
            if !didConsumeStartupVideo { didConsumeStartupVideo = true }
            appendActiveRootRoute(route)
        }
        if opensFromStartup {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction, push)
        } else {
            withAnimation(.smooth(duration: 0.30), push)
        }
    }
    func beginPlaybackPreload(for video: VideoItem) {
        guard !video.bvid.isEmpty, !video.bvid.hasPrefix("av"), !video.isPGCEpisode,
            recentPlaybackPreloadGate.shouldBeginPreload(for: video.bvid)
        else { return }
        let preferredQuality = dependencies.libraryStore.effectivePreferredVideoQuality
        let cdnPreference = dependencies.libraryStore.effectivePlaybackCDNPreference
        let api = dependencies.api
        let allowsCloudHistoryPrefetch =
            video.aid.map { $0 > 0 } == true && !dependencies.libraryStore.incognitoModeEnabled
        Task.detached(priority: .userInitiated) {
            await VideoPreloadCenter.shared.updatePlaybackPreferences(
                preferredQuality: preferredQuality, cdnPreference: cdnPreference)
            await VideoPreloadCenter.shared.prioritizePlayback(for: video)
            if allowsCloudHistoryPrefetch, let aid = video.aid {
                await VideoPreloadCenter.shared.prefetchCloudHistoryProgress(aid: aid, api: api)
            }
            await VideoPreloadCenter.shared.preloadPlayInfo(
                video, api: api, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
                priority: .userInitiated, warmsMedia: true, mediaWarmupMode: .full, mediaWarmupDelay: 0,
                preloadSource: "manual")
        }
    }
    func restoreLiveRoomPlaybackUIForPictureInPicture(_ room: LiveRoom) async -> Bool {
        let released = await restorePictureInPictureRoute(
            room,
            beforeAppend: { if !didConsumeStartupLiveRoom { didConsumeStartupLiveRoom = true } },
            maxAttempts: 35
        ) {
            !SystemMiniPlayerCoordinator.shared.hasRetainedLiveSession(for: room.roomID)
        }
        return released && !SystemMiniPlayerCoordinator.shared.hasRetainedLiveSession(for: room.roomID)
    }
    func restoreVideoPlaybackUIForPictureInPicture(_ video: VideoItem) async -> Bool {
        if !SystemMiniPlayerCoordinator.shared.hasRetainedSession(for: video) { beginPlaybackPreload(for: video) }
        return await restorePictureInPictureRoute(
            video,
            beforeAppend: { if !didConsumeStartupVideo { didConsumeStartupVideo = true } },
            maxAttempts: 25
        ) {
            !SystemMiniPlayerCoordinator.shared.hasRetainedSession(for: video)
        }
    }
    private func restorePictureInPictureRoute<Route: Hashable>(
        _ route: Route, beforeAppend: () -> Void = {}, maxAttempts: Int, isSessionReleased: () -> Bool
    ) async -> Bool {
        AppOrientationLock.restorePortrait()
        let targetCount = activeRootNavigationPathCount + 1
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            beforeAppend()
            appendActiveRootRoute(route)
        }
        for _ in 0..<maxAttempts {
            await Task.yield()
            if activeRootNavigationPathCount >= targetCount, isSessionReleased() { break }
            try? await Task.sleep(nanoseconds: 12_000_000)
        }
        return activeRootNavigationPathCount >= targetCount
    }
}

@MainActor final class RecentPlaybackPreloadGate {
    private var recentTimes: [String: Date] = [:]
    func shouldBeginPreload(for bvid: String, now: Date = Date()) -> Bool {
        if let lastPreload = recentTimes[bvid], now.timeIntervalSince(lastPreload) < 1.2 { return false }
        recentTimes[bvid] = now
        recentTimes = recentTimes.filter { now.timeIntervalSince($0.value) < 8 }
        if recentTimes.count > 16 {
            let keptKeys = Set(recentTimes.sorted { $0.value > $1.value }.prefix(16).map(\.key))
            recentTimes = recentTimes.filter { keptKeys.contains($0.key) }
        }
        return true
    }
}

private extension View {
    @ViewBuilder func adaptiveRootTabViewStyle() -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            tabViewStyle(.sidebarAdaptable)
        } else {
            tabViewStyle(.tabBarOnly)
        }
    }
}
