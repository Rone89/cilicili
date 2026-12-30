import Combine
import Foundation
import SwiftUI
import UIKit

nonisolated enum AppTab: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case home, dynamic, favorites, messages, watchLater, history, live, mine, search
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: "首页"
        case .dynamic: "动态"
        case .favorites: "收藏"
        case .messages: "消息"
        case .watchLater: "稍后再看"
        case .history: "历史"
        case .live: "直播"
        case .mine: "我的"
        case .search: "搜索"
        }
    }
    var settingsTitle: String {
        switch self {
        case .favorites: "账号收藏"
        case .history: "观看记录"
        default: title
        }
    }
    var unselectedSystemImage: String {
        switch self {
        case .home: "house"
        case .dynamic: "safari"
        case .favorites: "star"
        case .messages: "bell"
        case .watchLater: "clock.badge.checkmark"
        case .history: "clock"
        case .live: "play.tv"
        case .mine: "person"
        case .search: "magnifyingglass"
        }
    }
    var selectedSystemImage: String {
        switch self {
        case .home: "house.fill"
        case .dynamic: "safari.fill"
        case .favorites: "star.fill"
        case .messages: "bell.fill"
        case .watchLater: "clock.badge.checkmark.fill"
        case .history: "clock.fill"
        case .live: "play.tv.fill"
        case .mine: "person.fill"
        case .search: "magnifyingglass"
        }
    }
    var systemImage: String { unselectedSystemImage }
    func tabBarSystemImage(isSelected: Bool) -> String {
        isSelected ? selectedSystemImage : unselectedSystemImage
    }
    @MainActor func tabBarIconImage(isSelected: Bool, showsLabel: Bool = true) -> UIImage {
        AppTabBarIconRenderer.image(for: self, isSelected: isSelected, showsLabel: showsLabel)
    }
    static let maxVisibleTabCount = 5
    var canHideFromRootTabBar: Bool { participatesInRootTabVisibilitySettings }
    var canReorderInRootTabBar: Bool { self != .search && participatesInRootTabVisibilitySettings }
    var participatesInRootTabVisibilitySettings: Bool { self != .live }
    static let defaultVisibleTabs: [AppTab] = [.home, .dynamic, .mine, .search]
    static let configurableTabs: [AppTab] = [
        .home, .dynamic, .favorites, .messages, .watchLater, .history, .mine, .search,
    ]
    static func hiddenDefaultRootPages(visibleTabs: [AppTab]) -> [AppTab] {
        defaultVisibleTabs.filter { $0.canHideFromRootTabBar && !visibleTabs.contains($0) }
    }
    static func normalizedVisibleTabs(_ tabs: [AppTab]) -> [AppTab] {
        let filtered = tabs.filter(\.participatesInRootTabVisibilitySettings)
        guard !filtered.isEmpty else { return defaultVisibleTabs }
        var ordered: [AppTab] = []
        var seen: Set<AppTab> = []
        var includesSearch = false
        for tab in filtered {
            if tab == .search {
                includesSearch = true
                continue
            }
            if seen.insert(tab).inserted { ordered.append(tab) }
        }
        let maxNonSearchCount = max(0, maxVisibleTabCount - (includesSearch ? 1 : 0))
        var result = Array(ordered.prefix(maxNonSearchCount))
        if includesSearch { result.append(.search) }
        return result.isEmpty ? defaultVisibleTabs : result
    }
}

/// Renders SF Symbols into cached 3x template bitmaps (`isSymbolImage == false`)
/// so iOS 26/27 `UITabBar` cannot auto-mutate unselected outline icons into `.fill`
/// while preserving native Liquid Glass tinting and matched optical bounds.
@MainActor enum AppTabBarIconRenderer {
    private struct CacheKey: Hashable {
        let tab: AppTab
        let isSelected: Bool
        let showsLabel: Bool
    }
    private static var cache: [CacheKey: UIImage] = [:]
    static let canvasSize = CGSize(width: 27, height: 24)
    static let symbolPointSize: CGFloat = 22
    static let iconOnlyCanvasSize = CGSize(width: 31, height: 28)
    static let iconOnlySymbolPointSize: CGFloat = 25
    private static let symbolConfiguration = UIImage.SymbolConfiguration(
        pointSize: symbolPointSize, weight: .semibold, scale: .medium)
    private static let iconOnlySymbolConfiguration = UIImage.SymbolConfiguration(
        pointSize: iconOnlySymbolPointSize, weight: .semibold, scale: .medium)
    private static let bottomBaselineInset: CGFloat = 0.5

    static func image(for tab: AppTab, isSelected: Bool, showsLabel: Bool = true) -> UIImage {
        let key = CacheKey(tab: tab, isSelected: isSelected, showsLabel: showsLabel)
        if let cached = cache[key] { return cached }
        let symbolName = tab.tabBarSystemImage(isSelected: isSelected)
        let rendered = renderTemplateSymbol(named: symbolName, centeredVertically: !showsLabel)
        cache[key] = rendered
        return rendered
    }

    static func renderTemplateSymbol(named symbolName: String, centeredVertically: Bool = false) -> UIImage {
        let config = centeredVertically ? iconOnlySymbolConfiguration : symbolConfiguration
        let targetCanvasSize = centeredVertically ? iconOnlyCanvasSize : canvasSize
        guard let source = UIImage(systemName: symbolName, withConfiguration: config) else {
            return UIImage()
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        let tintedSource = source.withTintColor(.black, renderingMode: .alwaysOriginal)
        let rendered = UIGraphicsImageRenderer(size: targetCanvasSize, format: format).image { _ in
            let maxW = targetCanvasSize.width
            let maxH = centeredVertically ? targetCanvasSize.height : (targetCanvasSize.height - bottomBaselineInset)
            let scaleRatio = min(1, min(maxW / max(tintedSource.size.width, 1), maxH / max(tintedSource.size.height, 1)))
            let drawSize = CGSize(
                width: tintedSource.size.width * scaleRatio,
                height: tintedSource.size.height * scaleRatio)
            let rawOriginY = centeredVertically
                ? (targetCanvasSize.height - drawSize.height) * 0.5
                : (targetCanvasSize.height - bottomBaselineInset - drawSize.height)
            let origin = CGPoint(
                x: ((targetCanvasSize.width - drawSize.width) * 0.5 * format.scale).rounded() / format.scale,
                y: (rawOriginY * format.scale).rounded() / format.scale)
            tintedSource.draw(in: CGRect(origin: origin, size: drawSize))
        }
        return rendered.withRenderingMode(.alwaysTemplate)
    }
}

struct RootTabScrollRequest: Equatable { private let id = UUID() }

extension EnvironmentValues {
    @Entry var rootTabScrollRequest: RootTabScrollRequest? = nil
    @Entry var showsHiddenRootPageSwitcher = false
    @Entry var rootHiddenPageSwitcher: RootHiddenPageSwitcher? = nil
    @Entry var hiddenRootMenuPages: [AppTab]? = nil
}

extension View {
    func formScrollsToTopOnRootTabReselection() -> some View {
        background(RootFormScrollToTopSource().frame(width: 0, height: 0))
    }
    func scrollsToTopOnRootTabReselection() -> some View { modifier(RootTabScrollToTopModifier()) }
}

private struct RootTabScrollToTopModifier: ViewModifier {
    @Environment(\.rootTabScrollRequest) private var request
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition()
    @State private var scrollState = ScrollState()
    private final class ScrollState { var isScrolledAwayFromTop = false }
    func body(content: Content) -> some View {
        content.scrollPosition($position).onScrollGeometryChange(for: Bool.self) {
            ($0.contentOffset.y + $0.contentInsets.top) > 0.5
        } action: { _, isScrolledAway in
            scrollState.isScrolledAwayFromTop = isScrolledAway
        }.onChange(of: request) { _, request in
            guard request != nil, scrollState.isScrolledAwayFromTop else { return }
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.34)) { position.scrollTo(edge: .top) }
        }
    }
}

private struct RootFormScrollToTopSource: UIViewRepresentable {
    @Environment(\.rootTabScrollRequest) private var request
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeUIView(context: Context) -> SourceView { SourceView(initialRequest: request) }
    func updateUIView(_ view: SourceView, context: Context) { view.scrollToTop(for: request, animated: !reduceMotion) }
    final class SourceView: UIView {
        private var lastRequest: RootTabScrollRequest?
        init(initialRequest: RootTabScrollRequest?) {
            lastRequest = initialRequest
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        func scrollToTop(for request: RootTabScrollRequest?, animated: Bool) {
            guard lastRequest != request else { return }
            lastRequest = request
            guard request != nil, window != nil, let scrollView = enclosingFormScrollView(),
                scrollView.contentOffset.y + scrollView.adjustedContentInset.top > 0.5
            else { return }
            scrollView.setContentOffset(
                CGPoint(x: scrollView.contentOffset.x, y: -scrollView.adjustedContentInset.top), animated: animated)
        }
        private func enclosingFormScrollView() -> UIScrollView? {
            var ancestor = superview
            while let view = ancestor {
                if let scrollView = formScrollView(in: view) { return scrollView }
                ancestor = view.superview
            }
            return nil
        }
        private func formScrollView(in view: UIView) -> UIScrollView? {
            guard !view.isHidden else { return nil }
            if let collectionView = view as? UICollectionView { return collectionView }
            for child in view.subviews { if let scrollView = formScrollView(in: child) { return scrollView } }
            return nil
        }
    }
}

struct RootHiddenPageSwitcher {
    let currentPage: AppTab
    let pages: [AppTab]
    var homeOptions: [HomePageOption] = []
    let onSelect: (AppTab) -> Void
    var onSelectHomeOption: ((HomePageOption) -> Void)? = nil
}

struct BottomBarBackButton: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.navigationHistoryContext) private var navigationHistory
    @Environment(\.navigationHistoryBackAction) private var envBackAction
    var allowsHistoryMenu = true
    var onBack: (() -> Void)? = nil
    var accessibilityIdentifier = "navigation.bottomBar.back"
    private func performBack() {
        if let onBack {
            onBack()
        } else if let envBackAction {
            envBackAction()
        } else {
            dismiss()
        }
    }
    var body: some View {
        if allowsHistoryMenu, let navigationHistory {
            VideoDetailHistoryBackMenu(
                history: navigationHistory, onBack: performBack, accessibilityIdentifier: accessibilityIdentifier)
        } else {
            Button(action: performBack) {
                Image(systemName: "chevron.backward").frame(width: 44, height: 44).contentShape(Circle())
            }.tint(.primary).foregroundStyle(.primary).accessibilityLabel("返回").accessibilityIdentifier(
                accessibilityIdentifier)
        }
    }
}

private struct BottomBarBackButtonModifier: ViewModifier {
    let isEnabled: Bool
    let showsToolbar: Bool
    let allowsHistoryMenu: Bool
    let onBack: (() -> Void)?
    func body(content: Content) -> some View {
        if isEnabled {
            content.navigationBarBackButtonHidden(true).toolbar {
                if showsToolbar {
                    ToolbarItem(placement: .bottomBar) {
                        BottomBarBackButton(allowsHistoryMenu: allowsHistoryMenu, onBack: onBack)
                    }
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                }
            }.toolbarBackground(.automatic, for: .bottomBar).toolbarVisibility(
                showsToolbar ? .visible : .automatic, for: .bottomBar
            ).nativeBottomScrollEdgeBlur(isEnabled: showsToolbar).background {
                VideoDetailSystemBackGestureBridge(onNavigationGestureBegan: {}, allowsSingleControllerNavigation: false)
                    .frame(width: 0, height: 0).allowsHitTesting(false)
            }
        } else {
            content
        }
    }
}

extension View {
    func bottomBarBackButton(
        isEnabled: Bool = true, showsToolbar: Bool = true, allowsHistoryMenu: Bool = true, onBack: (() -> Void)? = nil
    ) -> some View {
        modifier(
            BottomBarBackButtonModifier(
                isEnabled: isEnabled, showsToolbar: showsToolbar, allowsHistoryMenu: allowsHistoryMenu, onBack: onBack))
    }
}

struct RootMineNavigationDestination: View {
    let route: MineOverlayRoute
    @ObservedObject var holder: MineViewModelHolder
    let libraryStore: LibraryStore
    @ObservedObject var sessionStore: SessionStore
    let api: BiliAPIClient
    private var managesOwnBottomBar: Bool { route == .history || route == .favorites || route == .watchLater }
    var body: some View {
        Group { if route.isSettingsRoute { destinationContent.labelStyle(.titleOnly) } else { destinationContent } }
            .environment(\.isRootTabContent, false)
            .toolbarVisibility(.visible, for: .navigationBar).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(uiColor: .systemBackground).ignoresSafeArea())
            .bottomBarBackButton(isEnabled: !managesOwnBottomBar)
    }
    @ViewBuilder private var destinationContent: some View {
        switch route {
        case .accountMessages:
            if let viewModel = holder.accountMessageViewModel {
                AccountMessageCenterView(viewModel: viewModel)
            } else {
                ProgressView()
            }
        case .accountManagement:
            MineAccountManagementView(sessionStore: sessionStore, libraryStore: libraryStore, api: api)
        case .history: accountLibraryPage(kind: .history)
        case .favorites: accountLibraryPage(kind: .favorites)
        case .watchLater: accountLibraryPage(kind: .watchLater)
        case .interfaceSettings: MineInterfaceSettingsView(libraryStore: libraryStore)
        case .homeAndSearchSettings: MineHomeAndSearchSettingsView(libraryStore: libraryStore)
        case .detailAndCommentSettings: MineDetailAndCommentSettingsView(libraryStore: libraryStore)
        case .playbackSettings: MinePlaybackSettingsView(libraryStore: libraryStore, api: api)
        case .cacheSettings: ResourceCacheManagementView(mode: .user)
        case .settingsBackup: MineSettingsBackupView(libraryStore: libraryStore)
        case .developerDiagnostics: MineDeveloperDiagnosticsView(libraryStore: libraryStore, api: api)
        case .contentFilterSettings:
            MineContentFilterSettingsView(libraryStore: libraryStore, sessionStore: sessionStore, api: api)
        case .privacySettings: MinePrivacySettingsView(libraryStore: libraryStore)
        }
    }
    @ViewBuilder private func accountLibraryPage(kind: AccountLibraryKind) -> some View {
        if let viewModel = holder.viewModel {
            AccountLibraryListPage(kind: kind, viewModel: viewModel)
        } else {
            ProgressView().bottomBarBackButton()
        }
    }
}

@MainActor final class RootHomeViewModelHolder: ObservableObject {
    @Published var viewModel: HomeViewModel?
    func configure(
        api: BiliAPIClient, libraryStore: LibraryStore, sessionStore: SessionStore, initialMode: HomeFeedMode
    ) {
        if viewModel == nil {
            viewModel = HomeViewModel(
                api: api, libraryStore: libraryStore, sessionStore: sessionStore, initialMode: initialMode)
        }
    }
}

extension View {
    func videoDestinations(usesTransparentNavigationBar: Bool = false, navigationBarColorScheme: ColorScheme? = nil)
        -> some View
    {
        navigationDestination(for: VideoItem.self) { video in
            VideoDetailView(seedVideo: video).id(video.id).environment(
                \.videoDetailUsesTransparentNavigationBar, usesTransparentNavigationBar)
        }.navigationDestination(for: PortraitFeedRoute.self) { route in
            VideoDetailView(seedVideo: route.startVideo, portraitFeed: route.session)
                .id(ObjectIdentifier(route.session)).environment(
                    \.videoDetailUsesTransparentNavigationBar, usesTransparentNavigationBar)
        }.navigationDestination(for: PortraitFeedDetailRoute.self) { route in
            VideoDetailView(
                seedVideo: route.video, returnsToPortraitSwipeFeedOnPop: true,
                initialPortraitDetailResumeTime: route.initialResumeTime
            ).id(route.id).environment(
                \.videoDetailUsesTransparentNavigationBar, usesTransparentNavigationBar)
        }.navigationDestination(for: VideoCommentRoute.self) { route in
            VideoDetailView(seedVideo: route.video, initialCommentAnchor: route.anchor).id(route).environment(
                \.videoDetailUsesTransparentNavigationBar, usesTransparentNavigationBar)
        }.navigationDestination(for: PgcSeasonRoute.self) { route in
            DuoInnerFullscreenDestinationWrapper {
                PgcSeasonPlaybackRouteView(route: route).navigationHistoryTitle(route.title)
            }
        }.navigationDestination(for: VideoOwner.self) { owner in
            DuoInnerFullscreenDestinationWrapper {
                UploaderView(owner: owner).navigationHistoryTitle(owner.name).toolbar(.visible, for: .navigationBar)
                    .toolbarColorScheme(navigationBarColorScheme, for: .navigationBar)
            }
        }.navigationDestination(for: LiveRoom.self) { room in
            LiveRoomDetailView(seedRoom: room, usesTransparentNavigationBar: usesTransparentNavigationBar).id(room.id)
                .navigationHistoryTitle(room.title)
        }.navigationDestination(for: ArticleRoute.self) { route in
            DuoInnerFullscreenDestinationWrapper {
                ArticleDetailDestination(route: route).navigationHistoryTitle(route.title).toolbar(
                    .visible, for: .navigationBar
                ).toolbarColorScheme(navigationBarColorScheme, for: .navigationBar)
            }
        }.navigationDestination(for: SearchKeywordRoute.self) { route in
            DuoInnerFullscreenDestinationWrapper {
                SearchKeywordDestinationView(route: route).toolbar(
                    .visible, for: .navigationBar
                ).toolbarColorScheme(navigationBarColorScheme, for: .navigationBar)
            }
        }.navigationDestination(for: TopicDetailRoute.self) { route in
            DuoInnerFullscreenDestinationWrapper {
                TopicDetailDestinationView(route: route)
                    .toolbar(.visible, for: .navigationBar)
                    .toolbarColorScheme(navigationBarColorScheme, for: .navigationBar)
            }
        }.navigationDestination(for: MusicDetailRoute.self) { route in
            DuoInnerFullscreenDestinationWrapper {
                MusicDetailDestinationView(route: route)
                    .toolbar(.visible, for: .navigationBar)
                    .toolbarColorScheme(navigationBarColorScheme, for: .navigationBar)
            }
        }
    }
}

private struct DuoInnerFullscreenDestinationWrapper<Content: View>: View {
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoInnerDisplay
    @Environment(\.isDuoFoldedCoverDisplay) private var isDuoFoldedCoverDisplay
    @Environment(\.disablesDuoVerticalBar) private var disablesDuoVerticalBar
    @ViewBuilder let content: () -> Content
    var body: some View {
        content().adaptiveDuoFullscreenChrome(
            isHidden: disablesDuoVerticalBar,
            statusBarHidden: isDuoInnerDisplay || isDuoFoldedCoverDisplay || UIDevice.current.userInterfaceIdiom == .pad,
            persistentOverlaysHidden: isDuoInnerDisplay)
    }
}

enum RootTab: String, Hashable {
    case home, search, dynamic, favorites, messages, watchLater, history, live, mine
    init(appTab: AppTab) {
        switch appTab {
        case .home: self = .home
        case .search: self = .search
        case .dynamic: self = .dynamic
        case .favorites: self = .favorites
        case .messages: self = .messages
        case .watchLater: self = .watchLater
        case .history: self = .history
        case .live: self = .live
        case .mine: self = .mine
        }
    }
    init?(argumentValue: String) {
        let normalized = argumentValue.lowercased()
        if normalized == "watchlater" {
            self = .watchLater
            return
        }
        guard let tab = RootTab(rawValue: normalized) else { return nil }
        self = tab
    }
    var appTab: AppTab {
        switch self {
        case .home: .home
        case .search: .search
        case .dynamic: .dynamic
        case .favorites: .favorites
        case .messages: .messages
        case .watchLater: .watchLater
        case .history: .history
        case .live: .live
        case .mine: .mine
        }
    }
    var title: String { appTab.title }
    var systemImage: String { appTab.systemImage }
}

extension RootTabView {
    static func initialVisibleRootTabs(
        userDefaults: UserDefaults = .standard,
        isPhoneIdiom: Bool = UIDevice.current.userInterfaceIdiom == .phone
    ) -> [AppTab] {
        let storedTabs = LibraryStore.storedVisibleRootTabs(userDefaults: userDefaults)
        let visibleHomeOptions = LibraryStore.storedVisibleHomePageOptions(userDefaults: userDefaults)
        let defaultHomePage = LibraryStore.storedDefaultHomePageOption(userDefaults: userDefaults)
        return RootDefaultPortraitStreamTabPolicy.effectiveVisibleRootTabs(
            storedVisibleTabs: storedTabs,
            defaultHomePage: defaultHomePage,
            visibleHomeOptions: visibleHomeOptions,
            isPhoneIdiom: isPhoneIdiom)
    }
    static func resolvedInitialTab(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        visibleRootTabs: [AppTab] = initialVisibleRootTabs()
    ) -> RootTab {
        if argumentValue(after: "--start-live-room", in: arguments) != nil { return .live }
        if let value = argumentValue(after: "--start-tab", in: arguments), let tab = RootTab(argumentValue: value) {
            return tab
        }
        return RootTab(appTab: visibleRootTabs.first ?? .home)
    }
    static func initialSelectedTab(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        visibleRootTabs: [AppTab] = initialVisibleRootTabs()
    ) -> AppTab {
        let tab = resolvedInitialTab(arguments: arguments, visibleRootTabs: visibleRootTabs)
        if tab == .live {
            return visibleRootTabs.contains(.home) ? .home : (visibleRootTabs.first ?? .home)
        }
        return tab.appTab
    }
    static var initialTab: RootTab { resolvedInitialTab() }
    nonisolated static func argumentValue(
        after flag: String, in arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> String? {
        guard let index = arguments.firstIndex(of: flag) else { return nil }
        let valueIndex = arguments.index(after: index)
        guard arguments.indices.contains(valueIndex) else { return nil }
        let value = arguments[valueIndex].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
    nonisolated static func argumentInt(after flag: String) -> Int? { argumentValue(after: flag).flatMap(Int.init) }
    nonisolated static func seedVideo(bvid: String) -> VideoItem {
        VideoItem(
            bvid: bvid, aid: nil, title: "正在加载", pic: nil, desc: nil, duration: nil, pubdate: nil, owner: nil,
            stat: nil, cid: nil, pages: nil, dimension: nil,
            pgcEpisodeID: bvid.hasPrefix("ep") ? Int(bvid.dropFirst(2)) : nil)
    }
    nonisolated static func seedLiveRoom(roomID: Int) -> LiveRoom {
        LiveRoom(
            roomID: roomID, title: "正在进入直播间", uname: "直播间", uid: nil, face: nil, cover: nil, keyframe: nil, online: nil,
            areaName: nil, parentAreaName: nil, liveStatus: 1)
    }
    nonisolated static func seedUploader(mid: Int) -> VideoOwner { VideoOwner(mid: mid, name: "用户主页", face: nil) }
    var hiddenRootPageHostTab: AppTab {
        RootDefaultPortraitStreamTabPolicy.hiddenPageHostTab(in: displayedRootTabs)
    }
    var homeMenuRootPages: [AppTab] {
        RootDefaultPortraitStreamTabPolicy.homeMenuRootPages(
            hostTab: hiddenRootPageHostTab, hiddenPages: hiddenRootPages)
    }
    var hiddenPageSwitcherPages: [AppTab] {
        RootDefaultPortraitStreamTabPolicy.switcherPages(
            hostTab: hiddenRootPageHostTab, hiddenPages: hiddenRootPages)
    }
    var tabSelection: Binding<AppTab> {
        Binding(
            get: { isShowingHiddenRootPage ? hiddenRootPageHostTab : selectedTab },
            set: { tab in
                guard tab != selectedTab else {
                    guard activeRootNavigationPathIsEmpty else { return }
                    rootTabScrollRequests[tab] = RootTabScrollRequest()
                    if tab == .search { rootSearchActivationRequestID &+= 1 }
                    return
                }
                selectAvailableRootTab(tab)
            })
    }
    func selectAvailableRootTab(_ tab: AppTab) {
        openedHiddenRootPage = false
        selectedTab = isAvailableRootTab(tab) ? tab : fallbackRootTab(for: tab)
    }
    func selectRootPageFromMenu(_ tab: AppTab) {
        guard tab.canHideFromRootTabBar else { return }
        openedHiddenRootPage = !visibleRootTabs.contains(tab)
        selectedTab = tab
    }
    var isShowingHiddenRootPage: Bool { openedHiddenRootPage && !displayedRootTabs.contains(selectedTab) }
    var hidesRootTabBarForDefaultPortraitStream: Bool {
        let snapshot = runtimeSettings.currentSnapshot(fallback: dependencies.libraryStore)
        return RootDefaultPortraitStreamTabPolicy.hidesRootTabBar(
            storedVisibleTabs: snapshot.visibleRootTabs,
            defaultHomePage: snapshot.defaultHomePageOption,
            visibleHomeOptions: snapshot.visibleHomePageOptions,
            isPhoneIdiom: UIDevice.current.userInterfaceIdiom == .phone)
    }
    var hiddenRootPages: [AppTab] {
        let snapshot = runtimeSettings.currentSnapshot(fallback: dependencies.libraryStore)
        return RootDefaultPortraitStreamTabPolicy.menuRootPages(
            storedVisibleTabs: snapshot.visibleRootTabs,
            effectiveVisibleTabs: visibleRootTabs)
    }
    var visibleRootTabs: [AppTab] {
        let snapshot = runtimeSettings.currentSnapshot(fallback: dependencies.libraryStore)
        return RootDefaultPortraitStreamTabPolicy.effectiveVisibleRootTabs(
            storedVisibleTabs: snapshot.visibleRootTabs,
            defaultHomePage: snapshot.defaultHomePageOption,
            visibleHomeOptions: snapshot.visibleHomePageOptions,
            isPhoneIdiom: UIDevice.current.userInterfaceIdiom == .phone)
    }
    var displayedRootTabs: [AppTab] {
        if let hostedRootTabs { return hostedRootTabs }
        guard !openedHiddenRootPage, !visibleRootTabs.contains(selectedTab), !activeRootNavigationPathIsEmpty else {
            return visibleRootTabs
        }
        return AppTab.normalizedVisibleTabs(visibleRootTabs + [selectedTab])
    }
    func repairSelectedTabIfNeeded(visibleTabs: [AppTab]) {
        if visibleTabs.contains(selectedTab) {
            openedHiddenRootPage = false
            return
        }
        if hidesRootTabBarForDefaultPortraitStream, selectedTab.canHideFromRootTabBar {
            openedHiddenRootPage = true
            return
        }
        guard !openedHiddenRootPage, activeRootNavigationPathIsEmpty else { return }
        selectedTab = fallbackRootTab(for: selectedTab, visibleTabs: visibleTabs)
    }
    func isAvailableRootTab(_ tab: AppTab) -> Bool { visibleRootTabs.contains(tab) }
    func fallbackRootTab(for _: AppTab, visibleTabs: [AppTab]? = nil) -> AppTab {
        let tabs = visibleTabs ?? visibleRootTabs
        return tabs.first ?? .home
    }
}
