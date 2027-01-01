import Combine
import Foundation
import SwiftUI

nonisolated private struct RootDisplayLayoutTraits: Equatable, Sendable {
    let isDuoUnfoldedInnerDisplay, isDuoFoldedCoverDisplay, isDuoVerticalBarSupported,
        restrictsHomeFeedLayoutToAdaptiveGrid, isLandscape: Bool
}

/// Light/dark decisions for the root window. On a video page in light appearance the window is forced dark, so the
/// status bar draws white over the black player, while pages keep rendering in light appearance.
enum RootAppearancePolicy {
    /// The appearance pages render in: the choice in settings, else the device setting.
    static func contentColorScheme(appearanceMode: AppAppearanceMode, systemColorScheme: ColorScheme) -> ColorScheme {
        appearanceMode.preferredColorScheme ?? systemColorScheme
    }
    static func usesVideoStatusBarContrast(
        isRequested: Bool, contentColorScheme: ColorScheme, isDuoInnerDisplay: Bool, isDuoFoldedCoverDisplay: Bool,
        hasKnownSystemAppearance: Bool = true
    ) -> Bool {
        hasKnownSystemAppearance && isRequested && contentColorScheme != .dark && !isDuoInnerDisplay
            && !isDuoFoldedCoverDisplay
    }
    /// The color scheme the root asks of its window; `nil` lets the window follow the device.
    static func windowColorScheme(usesVideoStatusBarContrast: Bool, appearanceMode: AppAppearanceMode) -> ColorScheme? {
        usesVideoStatusBarContrast ? .dark : appearanceMode.preferredColorScheme
    }
}

/// Reads the device's light/dark setting from the screen, which window and view overrides do not reach. The root view's
/// own `@Environment(\.colorScheme)` cannot serve: its `.preferredColorScheme(.dark)` on video pages turns that value
/// dark as well, and taking it for the device setting switched pages to dark appearance.
enum RootSystemAppearance {
    static func colorScheme(for style: UIUserInterfaceStyle) -> ColorScheme? {
        switch style {
        case .dark: .dark
        case .light: .light
        default: nil
        }
    }
    static func colorScheme(in windowScene: UIWindowScene?) -> ColorScheme? {
        guard let windowScene else { return nil }
        return colorScheme(for: windowScene.screen.traitCollection.userInterfaceStyle)
            ?? colorScheme(for: windowScene.traitCollection.userInterfaceStyle)
    }
}

/// Reports the device's light/dark setting when the view joins a window and whenever the window scene's style changes,
/// which still happens while the window itself is overridden.
private struct RootSystemAppearanceObserver: UIViewRepresentable {
    let onChange: (ColorScheme) -> Void
    func makeUIView(context _: Context) -> ObserverView { ObserverView(onChange: onChange) }
    func updateUIView(_ uiView: ObserverView, context _: Context) { uiView.onChange = onChange }
    final class ObserverView: UIView {
        var onChange: (ColorScheme) -> Void
        private weak var observedScene: UIWindowScene?
        private var sceneTraitRegistration: (any UITraitChangeRegistration)?
        init(onChange: @escaping (ColorScheme) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
            backgroundColor = .clear
            isUserInteractionEnabled = false
        }
        @available(*, unavailable) required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            observe(window?.windowScene)
            scheduleReport()
        }
        private func observe(_ scene: UIWindowScene?) {
            guard observedScene !== scene else { return }
            if let sceneTraitRegistration {
                observedScene?.unregisterForTraitChanges(sceneTraitRegistration)
                self.sceneTraitRegistration = nil
            }
            observedScene = scene
            sceneTraitRegistration = scene?.registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
                [weak self] (_: UIWindowScene, _: UITraitCollection) in self?.scheduleReport()
            }
        }
        /// Reports on the next turn of the main queue so SwiftUI state never changes inside a view update.
        private func scheduleReport() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let scheme = RootSystemAppearance.colorScheme(in: self.window?.windowScene)
                else { return }
                self.onChange(scheme)
            }
        }
    }
}

@MainActor private final class RootTabViewModelCache: ObservableObject {
    private(set) var existingHomeViewModel: HomeViewModel?
    let mine = MineViewModelHolder()
    let search = SearchViewModelHolder()
    let searchBottomAccessory = SearchBottomAccessoryStore()

    func homeViewModel(
        api: BiliAPIClient,
        libraryStore: LibraryStore,
        sessionStore: SessionStore,
        initialMode: HomeFeedMode
    ) -> HomeViewModel {
        if let existingHomeViewModel { return existingHomeViewModel }
        let created = HomeViewModel(
            api: api,
            libraryStore: libraryStore,
            sessionStore: sessionStore,
            initialMode: initialMode)
        existingHomeViewModel = created
        return created
    }
}

struct RootTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var environmentColorScheme
    @Environment(\.horizontalSizeClass) private var rootHorizontalSizeClass
    @State private var isVideoStatusBarContrastRequested = false
    @State private var isPortraitFeedDarkChromeRequested = false
    @State private var hidesPlaybackStatusBar = false
    @State private var observedSystemColorScheme: ColorScheme? = RootTabView.initialObservedSystemColorScheme()
    @State private var isDuoInnerFullscreenActive = RootTabView.initialDuoDisplayState().isInner
    @State private var isDuoFoldedCoverActive = RootTabView.initialDuoDisplayState().isCover
    @State private var isDuoVerticalBarSupported = RootTabView.initialDuoDisplayState().isVerticalBarSupported
    @State private var restrictsHomeFeedLayoutToAdaptiveGrid = UIDevice.current.userInterfaceIdiom == .pad
    @EnvironmentObject var dependencies: AppDependencies
    @StateObject var runtimeSettings = RootRuntimeSettingsStore()
    @StateObject private var viewModelCache = RootTabViewModelCache()
    var mineViewModelHolder: MineViewModelHolder { viewModelCache.mine }
    var searchViewModelHolder: SearchViewModelHolder { viewModelCache.search }
    var searchBottomAccessoryStore: SearchBottomAccessoryStore { viewModelCache.searchBottomAccessory }
    @State var hostedRootTabs: [AppTab]?
    @State var openedHiddenRootPage = false
    @State var selectedTab = Self.initialSelectedTab()
    @State var homePageSelection: HomePageSelection =
        Self.initialTab == .live
        ? .live
        : Self.initialBaseHomeSelection()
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
    @State var rootSearchActivationRequestID = 0
    @State var homeActionStore = HomeFeedScreenActionStore()
    @State var didConsumeStartupVideo = false
    @State var didConsumeStartupLiveRoom = false
    @State var didConsumeStartupUploader = false
    @State var didConsumeDefaultPortraitStreamLaunch = false
    @State private var showsColdLaunchPortraitCurtain = Self.shouldShowColdLaunchPortraitCurtain()
    @State private var defaultPortraitStreamRetryTask: Task<Void, Never>?
    @State var inAppBrowserItem: InAppBrowserItem?
    @State var recentPlaybackPreloadGate = RecentPlaybackPreloadGate()
    @State var homePortraitFeedOpenGate = HomePortraitFeedOpenGate()
    let shouldStartDetail = ProcessInfo.processInfo.arguments.contains("--start-detail")
    let startBVID = Self.argumentValue(after: "--start-bvid")
    let startLiveRoomID = Self.argumentInt(after: "--start-live-room")
    let startUploaderMID = Self.argumentInt(after: "--start-uploader-mid")
    private static func initialBaseHomeSelection() -> HomePageSelection {
        HomePageOption.fallbackBaseFeedPage(
            for: LibraryStore.storedVisibleHomePageOptions(),
            defaultPage: LibraryStore.storedDefaultHomePageOption())
    }
    private static func shouldShowColdLaunchPortraitCurtain() -> Bool {
        let args = ProcessInfo.processInfo.arguments
        let hasLaunchOverride =
            args.contains("--start-detail")
            || argumentValue(after: "--start-bvid") != nil
            || argumentInt(after: "--start-live-room") != nil
            || argumentInt(after: "--start-uploader-mid") != nil
            || initialTab == .live || initialTab.appTab != .home
        return DefaultPortraitStreamLaunchPolicy.shouldShowColdLaunchCurtain(
            hasLaunchOverride: hasLaunchOverride,
            isPhoneIdiom: UIDevice.current.userInterfaceIdiom == .phone,
            defaultPage: LibraryStore.storedDefaultHomePageOption(),
            visibleOptions: LibraryStore.storedVisibleHomePageOptions())
    }
    private static func initialObservedSystemColorScheme() -> ColorScheme? {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            if let scheme = RootSystemAppearance.colorScheme(in: windowScene) {
                return scheme
            }
        }
        return nil
    }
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
    /// The device's light/dark setting. `environmentColorScheme` is only a fallback until the observer reports: on
    /// video pages it carries this view's own dark window override.
    private var systemColorScheme: ColorScheme { observedSystemColorScheme ?? environmentColorScheme }
    private func refreshSystemColorScheme() {
        guard
            let scheme = RootSystemAppearance.colorScheme(
                in: UIApplication.shared.playbackDetailForegroundKeyWindow?.windowScene)
        else { return }
        if observedSystemColorScheme != scheme { observedSystemColorScheme = scheme }
    }
    var body: some View {
        let rootSettings = runtimeSettings.currentSnapshot(fallback: dependencies.libraryStore)
        let resolvedContentScheme = RootAppearancePolicy.contentColorScheme(
            appearanceMode: rootSettings.appearanceMode, systemColorScheme: systemColorScheme)
        let hasKnownSystemAppearance =
            rootSettings.appearanceMode != .system || observedSystemColorScheme != nil
        let hasActiveDetailRoute = !activeRootNavigationPathIsEmpty
        let effectivePortraitFeedDarkChrome = hasActiveDetailRoute && isPortraitFeedDarkChromeRequested
        let usesVideoStatusBarContrast = RootAppearancePolicy.usesVideoStatusBarContrast(
            isRequested: (hasActiveDetailRoute && isVideoStatusBarContrastRequested) || showsColdLaunchPortraitCurtain,
            contentColorScheme: resolvedContentScheme,
            isDuoInnerDisplay: isDuoInnerFullscreenActive, isDuoFoldedCoverDisplay: isDuoFoldedCoverActive,
            hasKnownSystemAppearance: hasKnownSystemAppearance)
        let disablesDuoVerticalBar =
            (isDuoInnerFullscreenActive || isDuoFoldedCoverActive)
            ? rootSettings.duoBarAxis.disablesVerticalBar : false
        let isPadDisplay = UIDevice.current.userInterfaceIdiom == .pad
        let hidesGlobalStatusBar = AdaptiveLayoutPolicy.shouldHideRootBrowsingStatusBar(
            isDuoInnerDisplay: isDuoInnerFullscreenActive, isDuoFoldedCoverDisplay: isDuoFoldedCoverActive,
            isPadDisplay: isPadDisplay, hidesPlaybackStatusBar: hidesPlaybackStatusBar)
        let hidesGlobalHomeIndicator = AdaptiveLayoutPolicy.shouldHideRootBrowsingHomeIndicator(
            hidesPlaybackStatusBar: hidesPlaybackStatusBar)
        return rootTabBar.nativeBottomScrollEdgeBlur().overlay {
            if showsColdLaunchPortraitCurtain {
                PortraitFeedColdLaunchCurtain()
            }
        }.onGeometryChange(for: AdaptiveGeometryInput.self) { proxy in
            AdaptiveGeometryInput(size: proxy.size, safeAreaInsets: proxy.safeAreaInsets)
        } action: { input in
            let idiom = UIDevice.current.userInterfaceIdiom
            let window = UIApplication.shared.playbackDetailForegroundKeyWindow
            let isDuoUnfolded =
                AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(containerSize: input.size, userInterfaceIdiom: idiom)
                || (window.map {
                    AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                        containerSize: $0.bounds.size, userInterfaceIdiom: $0.traitCollection.userInterfaceIdiom)
                } ?? false)
            let isDuoFolded =
                !isDuoUnfolded
                && (AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(containerSize: input.size, userInterfaceIdiom: idiom)
                    || AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(for: window))
            let restrictsHomeLayout =
                AdaptiveLayoutPolicy.restrictsHomeFeedLayoutToAdaptiveGrid(
                    containerSize: input.size, safeAreaInsets: input.safeAreaInsets, userInterfaceIdiom: idiom)
                || AdaptiveLayoutPolicy.restrictsHomeFeedLayoutToAdaptiveGrid(for: window)
            let activeSize = (window?.bounds.size).flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil } ?? input.size
            let activeIdiom = window?.traitCollection.userInterfaceIdiom ?? idiom
            let supportsVerticalBar = AdaptiveLayoutPolicy.supportsDuoNativeVerticalBar(
                containerSize: activeSize, userInterfaceIdiom: activeIdiom)
            let nextValue = RootDisplayLayoutTraits(
                isDuoUnfoldedInnerDisplay: isDuoUnfolded, isDuoFoldedCoverDisplay: isDuoFolded,
                isDuoVerticalBarSupported: supportsVerticalBar,
                restrictsHomeFeedLayoutToAdaptiveGrid: restrictsHomeLayout,
                isLandscape: activeSize.width > activeSize.height)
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
            let widthInt = Int(activeSize.width.rounded())
            let heightInt = Int(activeSize.height.rounded())
            if widthInt > 0 && heightInt > 0 {
                let displayModeLabel: String
                if nextValue.isDuoUnfoldedInnerDisplay {
                    displayModeLabel = "Duo展开内屏 \(widthInt)×\(heightInt)"
                } else if nextValue.isDuoFoldedCoverDisplay {
                    displayModeLabel = "Duo合盖外屏 \(widthInt)×\(heightInt)"
                } else if activeIdiom == .pad {
                    displayModeLabel = "iPad \(widthInt)×\(heightInt)"
                } else {
                    displayModeLabel = "iPhone \(widthInt)×\(heightInt)"
                }
                StabilityDiagnosticsCoordinator.shared.updateDisplayMode(displayModeLabel)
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
            if isDuoInnerFullscreenActive || isDuoFoldedCoverActive || isPadDisplay || hidesPlaybackStatusBar {
                StatusBarStyleBridge(
                    style: .default, isHidden: hidesGlobalStatusBar, disablesVerticalBar: disablesDuoVerticalBar,
                    hidesHomeIndicator: hidesGlobalHomeIndicator
                ).frame(width: 0, height: 0).allowsHitTesting(false)
            }
        }.modifier(RootRoutingEnvironment(configure: configureRoutingActions)).environment(
            \.appThemeTintColor, rootSettings.appTintColor
        )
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
                \.videoCoverAspectRatio, rootSettings.videoCoverAspectRatio
            ).environment(
                \.padGridColumnDensity, rootSettings.padGridColumnDensity
            ).environment(
                \.nativePullRefreshSensitivity, rootSettings.nativePullRefreshSensitivity
            ).environment(
                \.bottomScrollEdgeBlurEnabled, rootSettings.bottomScrollEdgeBlurEnabled
            ).environment(
                \.visibleRootTabs, visibleRootTabs
            ).environment(\.hiddenRootMenuPages, homeMenuRootPages).environment(
                \.visibleHomePageOptions, rootSettings.visibleHomePageOptions
            ).environment(
                \.defaultHomePageOption, rootSettings.defaultHomePageOption
            ).environment(
                \.homeTopBarActions, resolvedHomeTopBarActions
            ).environment(
                \.portraitFeedHomeSwitcherActions,
                PortraitFeedHomeSwitcherActions(
                    onSelectHomePage: selectHomePageFromPortraitFeed,
                    onOpenRootPage: selectRootPageFromPortraitFeed,
                    onOpenVideoDetail: openVideoDetailFromPortraitFeed)
            ).environment(
                \.openURL,
                OpenURLAction { url in
                    guard AppLinkRouter.canHandle(url) else { return .systemAction }
                    openAppURL(url)
                    return .handled
                }
            ).environment(
                \.colorScheme, effectivePortraitFeedDarkChrome ? .dark : resolvedContentScheme
            ).preferredColorScheme(
                RootAppearancePolicy.windowColorScheme(
                    usesVideoStatusBarContrast: usesVideoStatusBarContrast,
                    appearanceMode: rootSettings.appearanceMode)
            ).onPreferenceChange(VideoDetailStatusBarContrastPreferenceKey.self) { requested in
                if isVideoStatusBarContrastRequested != requested { isVideoStatusBarContrastRequested = requested }
            }.onPreferenceChange(PortraitFeedDarkNavigationChromePreferenceKey.self) { requested in
                if isPortraitFeedDarkChromeRequested != requested { isPortraitFeedDarkChromeRequested = requested }
            }.onPreferenceChange(PlaybackDetailStatusBarHiddenPreferenceKey.self) { hidden in
                let effectiveHidden = (isDuoInnerFullscreenActive || isDuoFoldedCoverActive) ? false : hidden
                if hidesPlaybackStatusBar != effectiveHidden { hidesPlaybackStatusBar = effectiveHidden }
            }.onChange(of: environmentColorScheme) { _, _ in refreshSystemColorScheme() }.background {
                RootSystemAppearanceObserver { scheme in
                    if observedSystemColorScheme != scheme { observedSystemColorScheme = scheme }
                }.frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
            }.environment(
                \.appContentColorScheme,
                resolvedContentScheme
            ).sheet(item: $inAppBrowserItem) { item in
                InAppBrowserView(url: item.url).ignoresSafeArea().presentationSizing(.page)
                    .appSynchronizedSheetAppearance(colorScheme: resolvedContentScheme)
            }.presentsAppUpdateSheet(updateStore: dependencies.appUpdateStore).onAppear {
                refreshSystemColorScheme()
                let libraryStore = dependencies.libraryStore
                let settingsStore = runtimeSettings
                DispatchQueue.main.async { settingsStore.bind(libraryStore) }
                if AppOrientationLock.supportedOrientations == .portrait {
                    AppOrientationLock.reconcileDisplayOrientation(
                        in: UIApplication.shared.playbackDetailForegroundKeyWindow?.windowScene)
                }
            }.task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                runtimeSettings.bind(dependencies.libraryStore)
                AppIconController.apply(runtimeSettings.appIconStyle)
                PictureInPictureRestoreCoordinator.shared.restoreHandler = {
                    await restoreVideoPlaybackUIForPictureInPicture($0)
                }
                PictureInPictureRestoreCoordinator.shared.restoreLiveRoomHandler = {
                    await restoreLiveRoomPlaybackUIForPictureInPicture($0)
                }
                hostedRootTabs = visibleRootTabs
                repairSelectedTabIfNeeded(visibleTabs: visibleRootTabs)
                openStartupVideoIfNeeded()
                openStartupLiveRoomIfNeeded()
                openStartupUploaderIfNeeded()
                openDefaultPortraitStreamIfNeeded()
                dependencies.scheduleStartupWorkIfNeeded()
            }.task(id: dependencies.sessionStore.playbackCredentialVersion) { await refreshHomeMessageUnreadIfNeeded() }
            .onChange(of: visibleRootTabs) { _, tabs in
                guard activeRootNavigationPathIsEmpty else { return }
                repairSelectedTabIfNeeded(visibleTabs: tabs)
                hostedRootTabs = tabs
            }.onChange(of: activeRootNavigationPathCount) { _, count in
                homePortraitFeedOpenGate.cancel()
                if count == 0 {
                    repairSelectedTabIfNeeded(visibleTabs: visibleRootTabs)
                    hostedRootTabs = visibleRootTabs
                    StabilityDiagnosticsCoordinator.shared.updateActiveRoute("标签:\(selectedTab.title)")
                }
            }.onChange(of: selectedTab) { oldTab, tab in
                homePortraitFeedOpenGate.cancel()
                dependencies.libraryStore.syncDynamicFeedLayoutModeOnTabSelectionChange(
                    from: oldTab, to: tab, isDynamicDetailPresented: !dynamicNavigationPath.isEmpty)
                StabilityDiagnosticsCoordinator.shared.updateActiveRoute("标签:\(tab.title)")
            }
            .onChange(of: runtimeSettings.appIconStyle) { _, style in AppIconController.apply(style) }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { homePortraitFeedOpenGate.cancel() }
                switch phase {
                case .active:
                    refreshSystemColorScheme()
                    openDefaultPortraitStreamIfNeeded()
                    Task { await refreshHomeMessageUnreadIfNeeded() }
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
    private var usesBottomCompactTabBarOnPad: Bool {
        RootTabBarPlacementPolicy.usesCompactBottomTabBar(userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
    }
    func configureRoutingActions(_ routingActions: RootRoutingActionRegistry) {
        routingActions.update(
            openVideo: openVideo,
            openLiveRoom: openLiveRoom,
            prewarmLiveRoom: beginLiveRoomPreload,
            prewarmVideoRoute: beginPlaybackPreload,
            openPgcSeasonRoute: openPgcSeasonRoute,
            openVideoOwnerRoute: openVideoOwnerRoute,
            openAppURL: openAppURL,
            openSearchKeyword: openSearchKeyword
        )
    }

    private var rootTabBar: some View {
        let rootSettings = runtimeSettings.currentSnapshot(fallback: dependencies.libraryStore)
        let appTintColor = rootSettings.appTintColor
        let showsTabBarLabels = rootSettings.showsTabBarLabels
        let usesBottomFloatingTabBar = usesBottomCompactTabBarOnPad && displayedRootTabs.count > 1
        return Group {
            if displayedRootTabs.count == 1, let singleTab = displayedRootTabs.first {
                rootTabSlot(singleTab).tint(appTintColor)
            } else {
                TabView(selection: tabSelection) {
                    ForEach(displayedRootTabs.filter { $0 != .search }) { tab in
                        let tabIcon = tab.tabBarIconImage(isSelected: selectedTab == tab, showsLabel: showsTabBarLabels)
                        if tab == .messages {
                            RootMessagesTab(
                                unreadStore: mineViewModelHolder.unreadBadgeStore,
                                sessionStore: dependencies.sessionStore,
                                tabIcon: tabIcon,
                                showsTabBarLabels: showsTabBarLabels,
                                appTintColor: appTintColor,
                                rootHorizontalSizeClass: rootHorizontalSizeClass,
                                usesBottomFloatingTabBar: usesBottomFloatingTabBar
                            ) {
                                rootTabSlot(tab)
                            }
                        } else {
                            Tab(value: tab) {
                                rootTabSlot(tab).tint(appTintColor)
                                    .environment(\.horizontalSizeClass, rootHorizontalSizeClass)
                                    .environment(\.usesBottomFloatingTabBar, usesBottomFloatingTabBar)
                            } label: {
                                if showsTabBarLabels {
                                    Label {
                                        Text(tab.title)
                                    } icon: {
                                        Image(uiImage: tabIcon)
                                    }
                                } else {
                                    Image(uiImage: tabIcon)
                                        .accessibilityLabel(tab.title)
                                }
                            }
                        }
                    }
                    if displayedRootTabs.contains(.search) {
                        Tab(value: AppTab.search, role: .search) {
                            searchRootTabNavigationStack(detailPath: rootNavigationPathBinding(for: .search))
                                .tint(appTintColor)
                                .environment(\.horizontalSizeClass, rootHorizontalSizeClass)
                                .environment(\.usesBottomFloatingTabBar, usesBottomFloatingTabBar)
                        }
                    }
                }.tabViewSearchActivation(.searchTabSelection).adaptiveRootTabViewStyle()
                    .environment(
                        \.horizontalSizeClass, usesBottomCompactTabBarOnPad ? .compact : rootHorizontalSizeClass
                    ).tint(Color(uiColor: .label))
                    .id(RootTabBarPlacementPolicy.usesSearchTabRole(in: displayedRootTabs))
            }
        }.toolbarVisibility(visibleRootTabs.count == 1 ? .hidden : .automatic, for: .tabBar)
            .tabBarMinimizeBehavior(runtimeSettings.minimizesTabBarOnScroll ? .onScrollDown : .never)
    }
    private func rootTabSlot(_ tab: AppTab) -> some View {
        let hostTab = hiddenRootPageHostTab
        let page = tab == hostTab && isShowingHiddenRootPage ? selectedTab : tab
        let isHostingHiddenPage = page != tab
        let showsPageSwitcher =
            isHostingHiddenPage || (tab == hostTab && tab != .home && !hiddenRootPages.isEmpty)
        return rootTabNavigationStack(
            for: page, slotTab: tab, detailPath: rootNavigationPathBinding(for: page),
            showsPageSwitcher: showsPageSwitcher, isHostingHiddenPage: isHostingHiddenPage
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
            ).task {
                switch route {
                case .accountMessages:
                    _ = mineViewModelHolder.ensureAccountMessageViewModel(
                        sessionStore: dependencies.sessionStore,
                        accountMessageService: dependencies.accountMessageService)
                case .history, .favorites, .watchLater:
                    mineViewModelHolder.configure(
                        api: dependencies.api, sessionStore: dependencies.sessionStore,
                        accountMessageService: dependencies.accountMessageService)
                default:
                    break
                }
            }.adaptiveDuoFullscreenChrome(
                isHidden: disablesDuoVerticalBar, statusBarHidden: hidesGlobalStatusBar,
                persistentOverlaysHidden: hidesPlaybackStatusBar
            ).toolbarColorScheme(
                navigationBarColorScheme, for: .navigationBar
            ).navigationHistoryTitle(route.navigationDisplayTitle)
        }.navigationDestination(for: FavoriteFolderRoute.self) { route in
            RootFavoriteFolderDestination(
                holder: mineViewModelHolder, folder: route.folder, dependencies: dependencies
            ).environment(\.isRootTabContent, false).adaptiveDuoFullscreenChrome(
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
            RootAccountMessageCenterDestination(
                holder: mineViewModelHolder, route: route, dependencies: dependencies
            ).environment(\.isRootTabContent, false).adaptiveDuoFullscreenChrome(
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
        for tab: AppTab, slotTab: AppTab, detailPath: Binding<NavigationPath>, showsPageSwitcher: Bool,
        isHostingHiddenPage: Bool
    ) -> some View {
        let rootSettings = runtimeSettings.currentSnapshot(fallback: dependencies.libraryStore)
        let disablesDuoVerticalBar =
            (isDuoInnerFullscreenActive || isDuoFoldedCoverActive)
            ? rootSettings.duoBarAxis.disablesVerticalBar : false
        let isPadDisplay = UIDevice.current.userInterfaceIdiom == .pad
        let hidesGlobalStatusBar = AdaptiveLayoutPolicy.shouldHideRootBrowsingStatusBar(
            isDuoInnerDisplay: isDuoInnerFullscreenActive, isDuoFoldedCoverDisplay: isDuoFoldedCoverActive,
            isPadDisplay: isPadDisplay, hidesPlaybackStatusBar: hidesPlaybackStatusBar)
        let usesTransparentPlaybackNavigationBar =
            [.home, .mine, .search, .live, .favorites, .messages, .watchLater, .history].contains(tab)
            || (tab == .dynamic
                && (rootSettings.visibleDynamicFeedKinds.count > 1
                    || rootSettings.visibleDynamicFeedLayoutModes.count > 1 || showsPageSwitcher))
        let navigationBarColorScheme = RootAppearancePolicy.contentColorScheme(
            appearanceMode: rootSettings.appearanceMode, systemColorScheme: systemColorScheme)
        NavigationStack(path: detailPath) {
            attachRootDestinations(
                to: rootTabContentWithChrome(for: tab, detailPath: detailPath).adaptiveDuoFullscreenChrome(
                    isHidden: disablesDuoVerticalBar, statusBarHidden: hidesGlobalStatusBar,
                    persistentOverlaysHidden: hidesPlaybackStatusBar
                ).environment(\.padGridColumnDensity, rootSettings.padGridColumnDensity)
                    .environment(\.bottomScrollEdgeBlurEnabled, rootSettings.bottomScrollEdgeBlurEnabled)
                    .environment(\.rootTabScrollRequest, rootTabScrollRequests[tab]).environment(
                    \.showsHiddenRootPageSwitcher, showsPageSwitcher
                ).environment(
                    \.rootHiddenPageSwitcher,
                    showsPageSwitcher
                        ? RootHiddenPageSwitcher(
                            currentPage: tab,
                            pages: hiddenPageSwitcherPages,
                            homeOptions: HomePageOption.homeMenuOptions(
                                from: rootSettings.visibleHomePageOptions, allowsPortraitStream: true),
                            onSelect: { selectRootPageFromMenu($0) },
                            onSelectHomeOption: { selectHomeOptionFromHiddenPage($0) }
                        ) : nil
                ).toolbarBackground(.hidden, for: .navigationBar).toolbarColorScheme(
                    navigationBarColorScheme, for: .navigationBar
                ).navigationTitle("").navigationHistoryTitle(tab.title).toolbarTitleDisplayMode(.inline),
                detailPath: detailPath, usesTransparentPlaybackNavigationBar: usesTransparentPlaybackNavigationBar,
                navigationBarColorScheme: navigationBarColorScheme, disablesDuoVerticalBar: disablesDuoVerticalBar,
                hidesGlobalStatusBar: hidesGlobalStatusBar)
        }.coordinatesRootTabBarTransitions(
            isDetailPresented: !detailPath.wrappedValue.isEmpty, hidesRootTabBar: visibleRootTabs.count == 1,
            tabBarColorScheme: navigationBarColorScheme,
            displayedTabs: displayedRootTabs, showsTabBarLabels: rootSettings.showsTabBarLabels,
            onRootTabTap: selectedTab == tab ? { tabSelection.wrappedValue = slotTab } : nil,
            capturesSelectedTabTap: isHostingHiddenPage, isSearchTab: false
        ).navigationHistoryStack(path: detailPath, rootTitle: tab.title).nativeBottomScrollEdgeBlur()
    }
    private func searchRootTabNavigationStack(detailPath: Binding<NavigationPath>) -> some View {
        let rootSettings = runtimeSettings.currentSnapshot(fallback: dependencies.libraryStore)
        let disablesDuoVerticalBar =
            (isDuoInnerFullscreenActive || isDuoFoldedCoverActive)
            ? rootSettings.duoBarAxis.disablesVerticalBar : false
        let isPadDisplay = UIDevice.current.userInterfaceIdiom == .pad
        let hidesGlobalStatusBar = AdaptiveLayoutPolicy.shouldHideRootBrowsingStatusBar(
            isDuoInnerDisplay: isDuoInnerFullscreenActive, isDuoFoldedCoverDisplay: isDuoFoldedCoverActive,
            isPadDisplay: isPadDisplay, hidesPlaybackStatusBar: hidesPlaybackStatusBar)
        let navigationBarColorScheme = RootAppearancePolicy.contentColorScheme(
            appearanceMode: rootSettings.appearanceMode, systemColorScheme: systemColorScheme)
        return NavigationStack(path: detailPath) {
            attachRootDestinations(
                to: RootSearchTabSearchableContent(
                    holder: searchViewModelHolder,
                    accessoryStore: searchBottomAccessoryStore,
                    api: dependencies.api,
                    isSelectedTab: selectedTab == .search,
                    isDetailPresented: !detailPath.wrappedValue.isEmpty,
                    activationRequestID: rootSearchActivationRequestID,
                    disablesDuoVerticalBar: disablesDuoVerticalBar,
                    hidesGlobalStatusBar: hidesGlobalStatusBar,
                    hidesPlaybackStatusBar: hidesPlaybackStatusBar,
                    padGridColumnDensity: rootSettings.padGridColumnDensity,
                    bottomScrollEdgeBlurEnabled: rootSettings.bottomScrollEdgeBlurEnabled,
                    rootTabScrollRequest: rootTabScrollRequests[.search],
                    navigationBarColorScheme: navigationBarColorScheme
                ), detailPath: detailPath, usesTransparentPlaybackNavigationBar: true,
                navigationBarColorScheme: navigationBarColorScheme, disablesDuoVerticalBar: disablesDuoVerticalBar,
                hidesGlobalStatusBar: hidesGlobalStatusBar
            ).coordinatesRootTabBarTransitions(
                isDetailPresented: !detailPath.wrappedValue.isEmpty, hidesRootTabBar: visibleRootTabs.count == 1,
                tabBarColorScheme: navigationBarColorScheme,
                displayedTabs: displayedRootTabs, showsTabBarLabels: rootSettings.showsTabBarLabels,
                onRootTabTap: selectedTab == .search ? { tabSelection.wrappedValue = .search } : nil,
                capturesSelectedTabTap: false, isSearchTab: false)
        }.navigationHistoryStack(path: detailPath, rootTitle: AppTab.search.title).nativeBottomScrollEdgeBlur()
    }
    private var resolvedHomeTopBarActions: HomeTopBarActions {
        let accountMessageViewModel = mineViewModelHolder.ensureAccountMessageViewModel(
            sessionStore: dependencies.sessionStore,
            accountMessageService: dependencies.accountMessageService,
            notifyObservers: false)
        return HomeTopBarActions(
            accountMessageViewModel: accountMessageViewModel,
            onOpenProfile: {
                if dependencies.sessionStore.isLoggedIn, let user = dependencies.sessionStore.user,
                    let mid = user.mid, mid > 0
                {
                    openVideoOwnerRoute(VideoOwner(mid: mid, name: user.uname ?? "", face: user.face))
                } else {
                    openMineOverlayRoute(.accountManagement)
                }
            },
            onOpenMessages: { openMineOverlayRoute(.accountMessages) },
            onOpenRootPage: selectRootPageFromMenu)
    }
    @ViewBuilder private func rootTabContentWithChrome(for tab: AppTab, detailPath: Binding<NavigationPath>)
        -> some View
    {
        Group {
            if tab == .home {
                rootTabContent(for: tab, detailPath: detailPath).environment(
                    \.homeTopBarActions, resolvedHomeTopBarActions)
            } else {
                rootTabContent(for: tab, detailPath: detailPath)
            }
        }.environment(\.isRootTabContent, true)
    }
    @ViewBuilder private func rootTabContent(for tab: AppTab, detailPath: Binding<NavigationPath>) -> some View {
        switch tab {
        case .home:
            let initialMode: HomeFeedMode =
                Self.initialBaseHomeSelection() == .feed(.popular) ? .popular : .recommend
            let viewModel = viewModelCache.homeViewModel(
                api: dependencies.api, libraryStore: dependencies.libraryStore,
                sessionStore: dependencies.sessionStore, initialMode: initialMode)
            HomeView(
                viewModel: viewModel, detailPath: detailPath, pageSelection: $homePageSelection,
                actionStore: homeActionStore,
                launchConfiguration: HomeFeedLaunchConfiguration(
                    autoOpenDetail: shouldAutoOpenDetail, startVideo: startBVID.map(Self.seedVideo),
                    onVideoSelect: openVideo, onFeedVideoSelect: openHomeFeedVideo,
                    onOpenPortraitStream: { openPortraitSwipeFeed() }))
        case .dynamic: DynamicView()
        case .favorites: rootAccountLibraryTabContent(kind: .favorites)
        case .messages: rootAccountMessagesTabContent()
        case .watchLater: rootAccountLibraryTabContent(kind: .watchLater)
        case .history: rootAccountLibraryTabContent(kind: .history)
        case .live: LiveView()
        case .mine:
            RootMineTabHost(
                holder: mineViewModelHolder,
                isSelectedTab: selectedTab == .mine,
                hasBackButton: !detailPath.wrappedValue.isEmpty,
                isDetailPresented: !detailPath.wrappedValue.isEmpty,
                onOpenRoute: openMineOverlayRoute)
        case .search:
            RootStandaloneSearchTabHost(
                holder: searchViewModelHolder,
                accessoryStore: searchBottomAccessoryStore,
                api: dependencies.api,
                isSelectedTab: selectedTab == .search,
                isDetailPresented: !detailPath.wrappedValue.isEmpty,
                activationRequestID: rootSearchActivationRequestID)
        }
    }
    @ViewBuilder private func rootAccountLibraryTabContent(kind: AccountLibraryKind) -> some View {
        RootAccountLibraryTabHost(kind: kind, holder: mineViewModelHolder, dependencies: dependencies)
    }
    @ViewBuilder private func rootAccountMessagesTabContent() -> some View {
        RootAccountMessagesTabHost(holder: mineViewModelHolder, dependencies: dependencies)
    }
    private func cancelMediaWarmupsIfEnvironmentConstrained() {
        let environment = PlaybackEnvironment.current
        guard environment.shouldPreferConservativePlayback || environment.isThermallyElevated else { return }
        Task { await VideoPreloadCenter.shared.cancelMediaWarmups(clearCache: false) }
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
        guard dependencies.sessionStore.isLoggedIn else { return }
        let accountMessageViewModel = mineViewModelHolder.ensureAccountMessageViewModel(
            sessionStore: dependencies.sessionStore,
            accountMessageService: dependencies.accountMessageService)
        await accountMessageViewModel.refreshUnread()
    }
    var shouldAutoOpenDetail: Bool { !didConsumeStartupVideo && shouldStartDetail && startBVID == nil }
    func openStartupVideoIfNeeded() {
        if !didConsumeStartupVideo, let startBVID {
            let startupVideo = Self.seedVideo(bvid: startBVID)
            openVideoPayload(video: startupVideo, route: startupVideo, traceSource: "startupVideo")
        }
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
    func openDefaultPortraitStreamIfNeeded() {
        let hasLaunchOverride =
            shouldStartDetail || startBVID != nil || startLiveRoomID != nil || startUploaderMID != nil
            || Self.initialTab == .live || Self.initialTab.appTab != .home
        let isOnHomeRoot = selectedTab == .home && homeNavigationPath.isEmpty && activeRootNavigationPathIsEmpty
        let decision = DefaultPortraitStreamLaunchPolicy.decision(
            didConsume: didConsumeDefaultPortraitStreamLaunch,
            hasLaunchOverride: hasLaunchOverride,
            isOnHomeRoot: isOnHomeRoot,
            defaultPage: dependencies.libraryStore.defaultHomePageOption,
            visibleOptions: dependencies.libraryStore.visibleHomePageOptions,
            isSceneActive: scenePhase == .active,
            hasForegroundKeyWindow: UIApplication.shared.playbackDetailForegroundKeyWindow != nil)
        switch decision {
        case .skipAndConsume:
            defaultPortraitStreamRetryTask?.cancel()
            defaultPortraitStreamRetryTask = nil
            didConsumeDefaultPortraitStreamLaunch = true
            dismissColdLaunchPortraitCurtain(afterNextFrame: false)
        case .waitForActiveWindow:
            guard defaultPortraitStreamRetryTask == nil else { return }
            defaultPortraitStreamRetryTask = Task { @MainActor in
                defer { defaultPortraitStreamRetryTask = nil }
                for _ in 0..<20 {
                    try? await Task.sleep(for: .milliseconds(50))
                    guard !Task.isCancelled, !didConsumeDefaultPortraitStreamLaunch else { return }
                    if scenePhase == .active, UIApplication.shared.playbackDetailForegroundKeyWindow != nil {
                        openDefaultPortraitStreamIfNeeded()
                        return
                    }
                }
                dismissColdLaunchPortraitCurtain(afterNextFrame: false)
            }
        case .launchNow:
            defaultPortraitStreamRetryTask?.cancel()
            defaultPortraitStreamRetryTask = nil
            didConsumeDefaultPortraitStreamLaunch = true
            openPortraitSwipeFeed(suppressPushAnimation: true) {
                dismissColdLaunchPortraitCurtain(afterNextFrame: true)
            }
        }
    }
    private func dismissColdLaunchPortraitCurtain(afterNextFrame: Bool) {
        guard showsColdLaunchPortraitCurtain else { return }
        if afterNextFrame {
            DispatchQueue.main.async {
                if showsColdLaunchPortraitCurtain {
                    showsColdLaunchPortraitCurtain = false
                }
            }
        } else {
            showsColdLaunchPortraitCurtain = false
        }
    }
    func selectHomePageFromPortraitFeed(_ selection: HomePageSelection) {
        homePageSelection = selection
        if case .feed(let mode) = selection {
            if let viewModel = viewModelCache.existingHomeViewModel {
                homeActionStore.mode.switchMode(
                    mode, viewModel: viewModel, scrollActions: homeActionStore.scroll,
                    nativeRefreshActionStore: homeActionStore.nativeRefresh)
            } else {
                _ = viewModelCache.homeViewModel(
                    api: dependencies.api, libraryStore: dependencies.libraryStore,
                    sessionStore: dependencies.sessionStore, initialMode: mode)
            }
        }
        if selectedTab != .home {
            selectRootPageFromMenu(.home)
        }
    }
    func selectRootPageFromPortraitFeed(_ tab: AppTab) {
        homePortraitFeedOpenGate.cancel()
        AppOrientationLock.restorePortrait()
        ActivePlaybackCoordinator.shared.stopActivePlayback()
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if !homeNavigationPath.isEmpty {
                homeNavigationPath.removeLast(homeNavigationPath.count)
            }
            selectRootPageFromMenu(tab)
        }
    }
    func selectHomeOptionFromHiddenPage(_ option: HomePageOption) {
        if option == .portraitStream {
            showsColdLaunchPortraitCurtain = true
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                openedHiddenRootPage = !visibleRootTabs.contains(.home)
                selectedTab = .home
            }
            DispatchQueue.main.async {
                openPortraitSwipeFeed(suppressPushAnimation: true) {
                    dismissColdLaunchPortraitCurtain(afterNextFrame: true)
                }
            }
            return
        }
        if let selection = option.asPageSelection {
            selectHomePageFromPortraitFeed(selection)
        }
        selectRootPageFromMenu(.home)
    }
    func openVideoDetailFromPortraitFeed(_ video: VideoItem, resumeTime: TimeInterval?) {
        openVideoPayload(
            video: video, route: PortraitFeedDetailRoute(video: video, initialResumeTime: resumeTime),
            traceSource: "openVideoDetailFromPortraitFeed")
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
        case .topic(let route): pushRootRoute(route)
        case .music(let route): pushRootRoute(route)
        case .browser(let url): inAppBrowserItem = InAppBrowserItem(url: url)
        }
    }
    func openPgcSeasonRoute(_ route: PgcSeasonRoute) { pushRootRoute(route) }
    func openVideoOwnerRoute(_ owner: VideoOwner) { if owner.mid > 0 { pushRootRoute(owner) } }
    func openSearchKeyword(_ keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pushRootRoute(SearchKeywordRoute(keyword: trimmed))
    }
    private func pushRootRoute<Route: Hashable>(_ route: Route) {
        AppOrientationLock.restorePortrait()
        withAnimation(.smooth(duration: 0.30)) { appendActiveRootRoute(route) }
    }
    func beginLiveRoomPreload(_ room: LiveRoom) {
        guard room.roomID > 0, !SystemMiniPlayerCoordinator.shared.hasRetainedLiveSession(for: room.roomID) else {
            return
        }
        LiveRoomPreloadCenter.shared.beginPreload(
            roomID: room.roomID,
            quality: dependencies.libraryStore.effectivePreferredLiveQuality,
            api: dependencies.api
        )
    }
    func openLiveRoomFromLink(_ room: LiveRoom) {
        AppOrientationLock.restorePortrait()
        SystemMiniPlayerCoordinator.shared.prepareForOpeningLiveRoom(room)
        beginLiveRoomPreload(room)
        if !activeRootNavigationPathIsEmpty { ActivePlaybackCoordinator.shared.stopActivePlayback() }
        withAnimation(.smooth(duration: 0.30)) {
            if homePageSelection != .live { homePageSelection = .live }
            selectAvailableRootTab(.home)
            appendActiveRootRoute(room)
        }
    }
    func openLiveRoom(_ room: LiveRoom) {
        StabilityDiagnosticsCoordinator.shared.updateActiveRoute("直播间 \(room.id)")
        AppOrientationLock.restorePortrait()
        SystemMiniPlayerCoordinator.shared.prepareForOpeningLiveRoom(room)
        beginLiveRoomPreload(room)
        if !activeRootNavigationPathIsEmpty { ActivePlaybackCoordinator.shared.stopActivePlayback() }
        withAnimation(.smooth(duration: 0.30)) { appendActiveRootRoute(room) }
    }
    func openMineOverlayRoute(_ route: MineOverlayRoute) {
        switch route {
        case .accountMessages:
            _ = mineViewModelHolder.ensureAccountMessageViewModel(
                sessionStore: dependencies.sessionStore,
                accountMessageService: dependencies.accountMessageService)
        case .history, .favorites, .watchLater:
            mineViewModelHolder.configure(
                api: dependencies.api, sessionStore: dependencies.sessionStore,
                accountMessageService: dependencies.accountMessageService)
        default:
            break
        }
        withAnimation(.smooth(duration: 0.30)) { appendActiveRootRoute(route) }
    }
    func openVideo(_ video: VideoItem) {
        openVideoRespectingPlaybackMode(video, source: nil, traceSource: "openVideo")
    }
    /// Taps in the home feed share the global video playback mode setting with all other video entry points.
    func openHomeFeedVideo(_ video: VideoItem, mode: HomeFeedMode) {
        let source = mode == .recommend ? viewModelCache.existingHomeViewModel : nil
        openVideoRespectingPlaybackMode(video, source: source, traceSource: "openHomeFeedVideo")
    }
    private func openVideoRespectingPlaybackMode(
        _ video: VideoItem, source: HomeViewModel?, traceSource: String
    ) {
        let playbackMode = dependencies.libraryStore.homeVideoPlaybackMode
        let hasRetainedMiniPlayer = SystemMiniPlayerCoordinator.shared.hasRetainedSession(for: video)
        guard HomePortraitPlaybackPolicy.shouldUsePortraitPlayerRouting(
            mode: playbackMode,
            isEligibleVideo: HomePortraitPlaybackPolicy.isEligible(video),
            isEligibleEnvironment: HomePortraitPlaybackPolicy.isEligibleEnvironment(
                window: UIApplication.shared.playbackDetailForegroundKeyWindow),
            hasRetainedMiniPlayer: hasRetainedMiniPlayer
        ) else {
            openVideoPayload(video: video, route: video, traceSource: traceSource)
            return
        }
        let metadataRatio = HomePortraitPlaybackPolicy.metadataAspectRatio(for: video)
        if playbackMode == .portrait || metadataRatio != nil {
            if HomePortraitPlaybackPolicy.opensPortraitFeed(mode: playbackMode, aspectRatio: metadataRatio) {
                openPortraitFeed(startingAt: video, source: source, allowsVerticalPaging: false)
            } else {
                openVideoPayload(video: video, route: video, traceSource: traceSource)
            }
            return
        }
        let gate = homePortraitFeedOpenGate
        guard let token = gate.begin(video.bvid) else { return }
        beginPlaybackPreload(for: video)
        let originTab = selectedTab
        let originPathCount = activeRootNavigationPathCount
        let preferredQuality = dependencies.libraryStore.effectivePreferredVideoQuality
        Task { @MainActor in
            let ratio = await HomePortraitPlaybackPolicy.resolvedAspectRatio(
                for: video, preferredQuality: preferredQuality)
            guard gate.consume(token), selectedTab == originTab,
                activeRootNavigationPathCount == originPathCount,
                dependencies.libraryStore.homeVideoPlaybackMode == .automatic
            else { return }
            if HomePortraitPlaybackPolicy.opensPortraitFeed(mode: .automatic, aspectRatio: ratio),
                HomePortraitPlaybackPolicy.isEligibleEnvironment(
                    window: UIApplication.shared.playbackDetailForegroundKeyWindow)
            {
                openPortraitFeed(startingAt: video, source: source, allowsVerticalPaging: false)
            } else {
                openVideoPayload(video: video, route: video, traceSource: traceSource)
            }
        }
    }
    /// Opens the dedicated 「视频流」 mode from the Home switcher menu: plays Bilibili's official Story
    /// recommendation stream (`/x/v2/feed/index/story`) with continuous up/down swiping and falls back to the
    /// portrait recommend stream if Story fails or returns empty.
    func openPortraitSwipeFeed(suppressPushAnimation: Bool = false, onComplete: (() -> Void)? = nil) {
        guard HomePortraitPlaybackPolicy.isPortraitSwipeFeedEligibleEnvironment(
            window: UIApplication.shared.playbackDetailForegroundKeyWindow)
        else {
            onComplete?()
            return
        }
        let homeViewModel = viewModelCache.existingHomeViewModel
        let libraryStore = dependencies.libraryStore
        let verticalOnly = libraryStore.portraitFeedVerticalOnlyEnabled
        let gate = homePortraitFeedOpenGate
        guard let token = gate.begin("__portrait_swipe_feed__") else {
            onComplete?()
            return
        }
        let blockedMIDs = libraryStore.blockedHomeRecommendationUPMIDs
        let filterConfiguration = libraryStore.videoRecommendationFilterConfiguration
        let api = dependencies.api
        Task { @MainActor in
            defer { onComplete?() }
            func filterStoryPage(_ raw: [VideoItem]) -> [VideoItem] {
                let filtered = VideoRecommendationFilter.filtered(
                    HomeRecommendationFeedbackPolicy.filtered(raw, blockedMIDs: blockedMIDs),
                    configuration: filterConfiguration, context: .feed)
                return PortraitFeedPagingPolicy.eligibleItems(filtered, verticalOnly: verticalOnly)
            }

            let usesStoryStream = PortraitFeedStreamSourcePreference.usesStoryStream(
                preference: libraryStore.portraitFeedStreamSourcePreference,
                isLoggedIn: dependencies.sessionStore.isLoggedIn,
                guestModeEnabled: libraryStore.guestModeEnabled)
            var storyPool: [VideoItem] = []
            var nextStoryDisplayID = 2
            var didFetchStorySuccessfully = false
            if usesStoryStream {
                if let page1 = try? await api.fetchStoryRecommendFeed(displayID: 1) {
                    didFetchStorySuccessfully = true
                    storyPool = filterStoryPage(page1)
                }
                if didFetchStorySuccessfully, storyPool.isEmpty,
                    let page2 = try? await api.fetchStoryRecommendFeed(displayID: 2)
                {
                    storyPool = filterStoryPage(page2)
                    nextStoryDisplayID = 3
                }
            }

            var pool = storyPool
            var streamKind: PortraitFeedStreamKind = .story(initialDisplayID: nextStoryDisplayID, seedAID: nil)
            var didFallbackFromStory = false
            var candidateSource: HomeViewModel? = nil
            if pool.isEmpty {
                if usesStoryStream {
                    didFallbackFromStory = true
                    dependencies.homeRecommendDiagnosticsStore.recordStoryFallback(
                        reason: didFetchStorySuccessfully ? "过滤后无可用视频（已切换普通推荐）" : "Story 接口请求失败（已切换普通推荐）")
                }
                var existingCandidates = PortraitFeedPagingPolicy.eligibleItems(homeViewModel?.portraitFeedVideos ?? [])
                if existingCandidates.isEmpty,
                    let cachedSnapshot = HomeFeedSnapshotCache.load(
                        mode: .recommend,
                        guestModeEnabled: libraryStore.guestModeEnabled,
                        recommendSource: libraryStore.homeRecommendFeedSourcePreference,
                        accountIdentityKey: dependencies.sessionStore.recommendCacheIdentityKey(
                            guestModeEnabled: libraryStore.guestModeEnabled,
                            multiAccountEnabled: libraryStore.multiAccountEnabled))
                {
                    existingCandidates = PortraitFeedPagingPolicy.eligibleItems(cachedSnapshot.videos)
                }
                pool = existingCandidates
                if pool.isEmpty {
                    let coordinator = HomeFeedPageCoordinator(
                        api: api, libraryStore: libraryStore, recommendCursorScope: .portraitFeed)
                    coordinator.resetCursor(for: .recommend)
                    pool = (try? await coordinator.fetchCurrentPage(for: .recommend, existingIDs: [])) ?? []
                    pool = PortraitFeedPagingPolicy.eligibleItems(pool)
                }
                if verticalOnly {
                    pool = await PortraitFeedRecommendProvider.hydrateMissingDimensionsIfNeeded(pool, api: api)
                    let verticalPool = pool.filter { PortraitFeedPagingPolicy.isVerticalVideo($0) }
                    if !verticalPool.isEmpty { pool = verticalPool }
                }
                streamKind = .recommend
                candidateSource = viewModelCache.existingHomeViewModel ?? homeViewModel
            }

            guard gate.consume(token), selectedTab == .home, homeNavigationPath.isEmpty,
                HomePortraitPlaybackPolicy.isPortraitSwipeFeedEligibleEnvironment(
                    window: UIApplication.shared.playbackDetailForegroundKeyWindow),
                let first = pool.first
            else { return }
            openPortraitFeed(
                startingAt: first, candidates: pool, source: candidateSource,
                allowsVerticalPaging: true, verticalOnlyFilter: verticalOnly,
                streamKind: streamKind, didFallbackFromStory: didFallbackFromStory,
                suppressTransitionAnimation: suppressPushAnimation)
        }
    }
    private func openPortraitFeed(
        startingAt video: VideoItem, candidates: [VideoItem]? = nil, source: HomeViewModel?,
        allowsVerticalPaging: Bool, verticalOnlyFilter: Bool = false,
        streamKind: PortraitFeedStreamKind = .recommend,
        didFallbackFromStory: Bool = false,
        suppressTransitionAnimation: Bool = false
    ) {
        let initialCandidates = allowsVerticalPaging ? (candidates ?? source?.portraitFeedVideos ?? [video]) : [video]
        let session = PortraitFeedSession(
            startVideo: video, candidates: initialCandidates, source: allowsVerticalPaging ? source : nil,
            allowsVerticalPaging: allowsVerticalPaging, verticalOnlyFilter: verticalOnlyFilter,
            streamKind: streamKind, didFallbackFromStory: didFallbackFromStory)
        openVideoPayload(
            video: video, route: PortraitFeedRoute(startVideo: video, session: session),
            traceSource: allowsVerticalPaging ? "openPortraitSwipeFeed" : "openPortraitSingleVideo",
            suppressTransitionAnimation: suppressTransitionAnimation)
    }
    func openVideoComment(_ route: VideoCommentRoute) {
        openVideoPayload(video: route.video, route: route, traceSource: "openVideoComment")
    }
    private func openVideoPayload<Route: Hashable>(
        video: VideoItem, route: Route, traceSource: String, suppressTransitionAnimation: Bool = false
    ) {
        homePortraitFeedOpenGate.cancel()
        AppOrientationLock.restorePortrait()
        SystemMiniPlayerCoordinator.shared.prepareForOpeningVideo(video)
        PlayerMetricsLog.record(.routeOpen, metricsID: video.bvid, title: video.title)
        if dependencies.libraryStore.videoDetailNavigationLatencyDiagnosticsEnabled {
            PlaybackDetailPerformanceMonitor.shared.beginNavigation(
                to: .video(video),
                detail: "source=\(traceSource) \(VideoDetailFormalPerformancePolicy.navigationTraceDetail)")
        }
        let hasRetainedMiniPlayer = SystemMiniPlayerCoordinator.shared.hasRetainedSession(for: video)
        let portraitRouteSession = (route as? PortraitFeedRoute)?.session
        let willPreheatDetailLaunch = (route is VideoItem || portraitRouteSession != nil) && !hasRetainedMiniPlayer
        if !hasRetainedMiniPlayer {
            beginPlaybackPreload(for: video, startsStandbyPrewarm: !willPreheatDetailLaunch)
        }
        if !activeRootNavigationPathIsEmpty { ActivePlaybackCoordinator.shared.pauseActivePlaybackForNavigation() }
        if willPreheatDetailLaunch {
            let resolvedSeed = dependencies.libraryStore.enrichedVideoWithLocalPGCIdentity(video)
            VideoDetailLaunchPreheater.shared.preheat(
                seedVideo: resolvedSeed, api: dependencies.api, libraryStore: dependencies.libraryStore,
                sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService,
                portraitFeed: portraitRouteSession)
        }
        let opensFromStartup = shouldStartDetail && !didConsumeStartupVideo
        let push = {
            if !didConsumeStartupVideo { didConsumeStartupVideo = true }
            appendActiveRootRoute(route)
        }
        if opensFromStartup || suppressTransitionAnimation {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction, push)
        } else {
            withAnimation(.smooth(duration: 0.30), push)
        }
    }
    nonisolated static func preloadGateKey(for video: VideoItem) -> String? {
        if video.isPGCEpisode {
            guard video.pgcEpisodeID != nil || video.pgcSeasonID != nil || !video.bvid.isEmpty else { return nil }
            return "pgc:\(video.pgcEpisodeID ?? 0):\(video.pgcSeasonID ?? 0):\(video.bvid)"
        }
        guard !video.bvid.isEmpty, !video.bvid.hasPrefix("av") else { return nil }
        return video.bvid
    }
    func beginPlaybackPreload(for video: VideoItem) {
        beginPlaybackPreload(for: video, startsStandbyPrewarm: true)
    }
    func beginPlaybackPreload(for video: VideoItem, startsStandbyPrewarm: Bool) {
        guard let gateKey = Self.preloadGateKey(for: video),
            recentPlaybackPreloadGate.shouldBeginPreload(for: gateKey)
        else { return }
        let preferredQuality = dependencies.libraryStore.effectivePreferredVideoQuality
        let cdnPreference = dependencies.libraryStore.effectivePlaybackCDNPreference
        let codecPreference = dependencies.libraryStore.videoCodecPreference
        let requiresHardwareDecode = dependencies.libraryStore.forceHardwareDecodeEnabled
        let prefersBackupAudioURL = dependencies.libraryStore.prefersBackupAudioURL
        let api = dependencies.api
        if video.isPGCEpisode {
            let cookieHeader = dependencies.sessionStore.cookieHeader()
            let autoplayEnabled = dependencies.libraryStore.videoDetailAutoplayEnabled
            let preloadTask = Task.detached(priority: .userInitiated) {
                await VideoPreloadCenter.shared.updatePlaybackPreferences(
                    preferredQuality: preferredQuality, cdnPreference: cdnPreference)
                await VideoPreloadCenter.shared.preloadPGCEpisode(
                    video, api: api, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
                    priority: .userInitiated)
            }
            if startsStandbyPrewarm {
                VideoPlaybackStandbyPool.shared.prewarmOnPress(
                    video: video, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
                    codecPreference: codecPreference, requiresHardwareDecode: requiresHardwareDecode,
                    prefersBackupAudioURL: prefersBackupAudioURL,
                    cookieHeader: cookieHeader, autoplayEnabled: autoplayEnabled, afterPreload: preloadTask)
            }
            return
        }
        let cookieHeader = dependencies.sessionStore.cookieHeader()
        let autoplayEnabled = dependencies.libraryStore.videoDetailAutoplayEnabled
        let startedSyncStandby = startsStandbyPrewarm && VideoPlaybackStandbyPool.shared.prewarmSynchronouslyIfCached(
            video: video, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
            codecPreference: codecPreference, requiresHardwareDecode: requiresHardwareDecode,
            prefersBackupAudioURL: prefersBackupAudioURL,
            cookieHeader: cookieHeader, autoplayEnabled: autoplayEnabled)
        let warmsMediaOnPress = !startedSyncStandby
        let pressMediaWarmupMode: VideoPreloadMediaWarmupMode =
            PlaybackEnvironment.current.shouldPreferConservativePlayback ? .routePlanOnly : .full
        let allowsCloudHistoryPrefetch =
            video.aid.map { $0 > 0 } == true && !dependencies.libraryStore.incognitoModeEnabled
        let preloadTask = Task.detached(priority: .userInitiated) {
            await VideoPreloadCenter.shared.beginFocusedPlaybackPreload(
                video, api: api, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
                warmsMedia: warmsMediaOnPress, mediaWarmupMode: pressMediaWarmupMode, mediaWarmupDelay: 0,
                preloadSource: "manual")
            if allowsCloudHistoryPrefetch, let aid = video.aid {
                await VideoPreloadCenter.shared.prefetchCloudHistoryProgress(aid: aid, api: api)
            }
        }
        if startsStandbyPrewarm && !startedSyncStandby {
            VideoPlaybackStandbyPool.shared.prewarmOnPress(
                video: video, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
                codecPreference: codecPreference, requiresHardwareDecode: requiresHardwareDecode,
                prefersBackupAudioURL: prefersBackupAudioURL,
                cookieHeader: cookieHeader, autoplayEnabled: autoplayEnabled, afterPreload: preloadTask)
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

private struct RootMessagesTab<Content: View>: TabContent {
    @ObservedObject var unreadStore: MineUnreadBadgeStore
    @ObservedObject var sessionStore: SessionStore
    let tabIcon: UIImage
    let showsTabBarLabels: Bool
    let appTintColor: Color
    let rootHorizontalSizeClass: UserInterfaceSizeClass?
    let usesBottomFloatingTabBar: Bool
    @ViewBuilder let content: () -> Content

    var body: some TabContent<AppTab> {
        Tab(value: AppTab.messages) {
            content()
                .tint(appTintColor)
                .environment(\.horizontalSizeClass, rootHorizontalSizeClass)
                .environment(\.usesBottomFloatingTabBar, usesBottomFloatingTabBar)
        } label: {
            if showsTabBarLabels {
                Label {
                    Text(AppTab.messages.title)
                } icon: {
                    Image(uiImage: tabIcon)
                }
            } else {
                Image(uiImage: tabIcon)
                    .accessibilityLabel(AppTab.messages.title)
            }
        }
        .badge(sessionStore.isLoggedIn ? unreadStore.totalUnreadMessageCount : 0)
    }
}

private struct RootSearchTabSearchableContent: View {
    @ObservedObject var holder: SearchViewModelHolder
    let accessoryStore: SearchBottomAccessoryStore
    let api: BiliAPIClient
    let isSelectedTab: Bool
    let isDetailPresented: Bool
    let activationRequestID: Int
    let disablesDuoVerticalBar: Bool
    let hidesGlobalStatusBar: Bool
    let hidesPlaybackStatusBar: Bool
    let padGridColumnDensity: PadGridColumnDensity
    let bottomScrollEdgeBlurEnabled: Bool
    let rootTabScrollRequest: RootTabScrollRequest?
    let navigationBarColorScheme: ColorScheme
    @State private var queryBuffer = ""
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        SearchView(
            holder: holder, accessoryStore: accessoryStore,
            searchText: queryBinding, isSearchFocused: $isSearchFocused,
            activationRequestID: activationRequestID, usesTabBarSearchIntegration: true,
            onSubmit: submitSearch
        )
        .environment(\.isRootTabContent, true)
        .adaptiveDuoFullscreenChrome(
            isHidden: disablesDuoVerticalBar, statusBarHidden: hidesGlobalStatusBar,
            persistentOverlaysHidden: hidesPlaybackStatusBar
        )
        .environment(\.padGridColumnDensity, padGridColumnDensity)
        .environment(\.bottomScrollEdgeBlurEnabled, bottomScrollEdgeBlurEnabled)
        .environment(\.rootTabScrollRequest, rootTabScrollRequest)
        .environment(\.showsHiddenRootPageSwitcher, false)
        .environment(\.rootHiddenPageSwitcher, nil)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(navigationBarColorScheme, for: .navigationBar)
        .navigationTitle("")
        .navigationHistoryTitle(AppTab.search.title)
        .toolbarTitleDisplayMode(.inline)
        .searchable(text: queryBinding, prompt: holder.searchPrompt)
        .searchPresentationToolbarBehavior(.avoidHidingContent)
        .searchFocused($isSearchFocused)
        .onSubmit(of: .search) {
            isSearchFocused = false
            submitSearch()
        }
        .onAppear {
            if let existing = holder.viewModel?.query, queryBuffer != existing {
                queryBuffer = existing
            }
        }
        .onReceive(holder.queryUpdates) { query in
            if queryBuffer != query { queryBuffer = query }
        }
        .onChange(of: isSelectedTab) { _, isSelected in
            if !isSelected { isSearchFocused = false }
        }
        .onChange(of: activationRequestID) { _, _ in
            if isSelectedTab, !isDetailPresented { isSearchFocused = true }
        }
        .onChange(of: isDetailPresented) { _, presented in
            if presented { isSearchFocused = false }
        }
        .onChange(of: isSearchFocused) { _, isFocused in
            accessoryStore.isSearchFocused = isFocused
        }
    }

    private var queryBinding: Binding<String> {
        Binding(
            get: { queryBuffer },
            set: { query in
                queryBuffer = query
                if holder.viewModel == nil, !query.isEmpty {
                    holder.configure(api: api)
                }
                guard let viewModel = holder.viewModel, viewModel.query != query else { return }
                viewModel.query = query
                viewModel.queryChanged()
            })
    }

    private func submitSearch() {
        if holder.viewModel == nil {
            holder.configure(api: api)
        }
        guard let viewModel = holder.viewModel else { return }
        if viewModel.query != queryBuffer {
            viewModel.query = queryBuffer
        }
        let keyword = viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        isSearchFocused = false
        Task { await viewModel.search(keyword) }
    }
}

private struct RootStandaloneSearchTabHost: View {
    @ObservedObject var holder: SearchViewModelHolder
    let accessoryStore: SearchBottomAccessoryStore
    let api: BiliAPIClient
    let isSelectedTab: Bool
    let isDetailPresented: Bool
    let activationRequestID: Int
    @State private var queryBuffer = ""
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        SearchView(
            holder: holder, accessoryStore: accessoryStore,
            searchText: queryBinding, isSearchFocused: $isSearchFocused,
            activationRequestID: activationRequestID,
            usesTabBarSearchIntegration: false, onSubmit: submitSearch
        )
        .onAppear {
            if let existing = holder.viewModel?.query, queryBuffer != existing {
                queryBuffer = existing
            }
        }
        .onReceive(holder.queryUpdates) { query in
            if queryBuffer != query { queryBuffer = query }
        }
        .onChange(of: isSelectedTab) { _, isSelected in
            if !isSelected { isSearchFocused = false }
        }
        .onChange(of: isDetailPresented) { _, presented in
            if presented { isSearchFocused = false }
        }
        .onChange(of: isSearchFocused) { _, isFocused in
            accessoryStore.isSearchFocused = isFocused
        }
    }

    private var queryBinding: Binding<String> {
        Binding(
            get: { queryBuffer },
            set: { query in
                queryBuffer = query
                if holder.viewModel == nil, !query.isEmpty {
                    holder.configure(api: api)
                }
                guard let viewModel = holder.viewModel, viewModel.query != query else { return }
                viewModel.query = query
                viewModel.queryChanged()
            })
    }

    private func submitSearch() {
        if holder.viewModel == nil {
            holder.configure(api: api)
        }
        guard let viewModel = holder.viewModel else { return }
        if viewModel.query != queryBuffer {
            viewModel.query = queryBuffer
        }
        let keyword = viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        isSearchFocused = false
        Task { await viewModel.search(keyword) }
    }
}

private struct RootMineTabHost: View {
    let holder: MineViewModelHolder
    let isSelectedTab: Bool
    let hasBackButton: Bool
    let isDetailPresented: Bool
    let onOpenRoute: (MineOverlayRoute) -> Void
    @State private var searchQuery = ""
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        MineView(
            holder: holder, searchText: $searchQuery, isSearchFocused: $isSearchFocused,
            hasBackButton: hasBackButton, onOpenRoute: onOpenRoute
        )
        .onChange(of: isSelectedTab) { _, isSelected in
            if !isSelected { isSearchFocused = false }
        }
        .onChange(of: isDetailPresented) { _, presented in
            if presented { isSearchFocused = false }
        }
    }
}

private struct RootFavoriteFolderDestination: View {
    @ObservedObject var holder: MineViewModelHolder
    let folder: FavoriteFolder
    let dependencies: AppDependencies

    var body: some View {
        if let viewModel = holder.viewModel {
            FavoriteFolderContentPage(folder: folder, viewModel: viewModel)
        } else {
            ProgressView().bottomBarBackButton().task {
                holder.configure(
                    api: dependencies.api, sessionStore: dependencies.sessionStore,
                    accountMessageService: dependencies.accountMessageService)
            }
        }
    }
}

private struct RootAccountMessageCenterDestination: View {
    @ObservedObject var holder: MineViewModelHolder
    let route: AccountMessageCenterRoute
    let dependencies: AppDependencies

    var body: some View {
        if let viewModel = holder.accountMessageViewModel {
            route.destinationView(viewModel: viewModel)
        } else {
            ProgressView().bottomBarBackButton().task {
                _ = holder.ensureAccountMessageViewModel(
                    sessionStore: dependencies.sessionStore,
                    accountMessageService: dependencies.accountMessageService)
            }
        }
    }
}

private struct RootAccountLibraryTabHost: View {
    let kind: AccountLibraryKind
    @ObservedObject var holder: MineViewModelHolder
    let dependencies: AppDependencies

    var body: some View {
        if let viewModel = holder.viewModel {
            AccountLibraryListPage(kind: kind, viewModel: viewModel)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(.systemBackground)).task {
                holder.configure(
                    api: dependencies.api, sessionStore: dependencies.sessionStore,
                    accountMessageService: dependencies.accountMessageService)
            }
        }
    }
}

private struct RootAccountMessagesTabHost: View {
    @ObservedObject var holder: MineViewModelHolder
    let dependencies: AppDependencies

    var body: some View {
        if let viewModel = holder.accountMessageViewModel {
            AccountMessageCenterView(viewModel: viewModel)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(.systemBackground)).task {
                _ = holder.ensureAccountMessageViewModel(
                    sessionStore: dependencies.sessionStore,
                    accountMessageService: dependencies.accountMessageService)
            }
        }
    }
}

private extension View {
    // Keep `.tabBarOnly` on iPad as well: `.sidebarAdaptable` leaves the system sidebar
    // open/swipeable over pushed full-bleed player & detail pages and conflicts with back swipe.
    @ViewBuilder func adaptiveRootTabViewStyle() -> some View {
        tabViewStyle(.tabBarOnly)
    }
}
