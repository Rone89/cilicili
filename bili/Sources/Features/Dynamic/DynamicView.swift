import Combine
import SwiftUI
import UIKit

struct DynamicView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    var body: some View {
        DynamicContentRoot(
            api: dependencies.api, libraryStore: dependencies.libraryStore, sessionStore: dependencies.sessionStore)
    }
}

struct DynamicContentRoot: View {
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoUnfoldedInnerDisplay
    @Environment(\.isRootTabContent) private var isRootTabContent
    @Environment(\.rootHiddenPageSwitcher) private var rootHiddenPageSwitcher
    @Environment(\.usesDuoVerticalBar) private var usesDuoVerticalBar
    let api: BiliAPIClient
    let libraryStore: LibraryStore
    @ObservedObject var sessionStore: SessionStore
    @StateObject private var runtimeSettings: DynamicRuntimeSettingsStore
    @StateObject private var holder: DynamicViewModelHolder
    @StateObject private var upHubModel: DynamicUPHubModel
    @StateObject private var titleState = FeedChromeTitleState()
    @State private var selectedFeed: DynamicFeedKind
    @State private var selectedUP: VideoOwner?
    @State private var showsUPSelector = false
    @State private var upHubAccountRevision = 0
    init(api: BiliAPIClient, libraryStore: LibraryStore, sessionStore: SessionStore) {
        self.api = api
        self.libraryStore = libraryStore
        self.sessionStore = sessionStore
        _runtimeSettings = StateObject(wrappedValue: DynamicRuntimeSettingsStore(libraryStore: libraryStore))
        _holder = StateObject(
            wrappedValue: DynamicViewModelHolder(api: api, libraryStore: libraryStore, sessionStore: sessionStore))
        _upHubModel = StateObject(wrappedValue: DynamicUPHubModel(api: api))
        _selectedFeed = State(initialValue: libraryStore.visibleDynamicFeedKinds.first ?? .all)
    }
    private var visibleFeedKinds: [DynamicFeedKind] { runtimeSettings.visibleDynamicFeedKinds }
    private var visibleLayoutModes: [DynamicFeedLayoutMode] { runtimeSettings.visibleDynamicFeedLayoutModes }
    private var usesRootNavigationToolbar: Bool { isRootTabContent }
    var body: some View {
        let usesPadInlineFeedSwitcher = DynamicTopBarLayoutPolicy.usesPadInlineFeedSwitcher(
            userInterfaceIdiom: UIDevice.current.userInterfaceIdiom,
            isDuoUnfoldedInnerDisplay: isDuoUnfoldedInnerDisplay,
            usesDuoVerticalBar: usesDuoVerticalBar,
            usesRootNavigationToolbar: usesRootNavigationToolbar,
            visibleFeedKindsCount: visibleFeedKinds.count)
        let usesDuoVerticalInnerOverlayFeedSwitcher =
            DynamicTopBarLayoutPolicy.usesDuoVerticalInnerOverlayFeedSwitcher(
                isDuoUnfoldedInnerDisplay: isDuoUnfoldedInnerDisplay,
                usesDuoVerticalBar: usesDuoVerticalBar,
                usesRootNavigationToolbar: usesRootNavigationToolbar,
                visibleFeedKindsCount: visibleFeedKinds.count)
        let usesTopSegmentedSwitcher = usesPadInlineFeedSwitcher || usesDuoVerticalInnerOverlayFeedSwitcher
        let floatingTitle = DynamicTopBarLayoutPolicy.floatingTitle(
            for: selectedFeed, usesTopSegmentedSwitcher: usesTopSegmentedSwitcher)
        Group {
            if selectedFeed == .up {
                GeometryReader { proxy in
                    let safeSize = AdaptiveLayoutPolicy.viewport(for: proxy, kind: .content).safeSize
                    let usesSplitTwoColumn = DynamicUPHubLayoutPolicy.usesSplitTwoColumn(
                        containerSize: safeSize,
                        horizontalSizeClass: horizontalSizeClass,
                        userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
                    if usesSplitTwoColumn || selectedUP == nil {
                        DynamicUPHubContainer(
                            api: api,
                            hubModel: upHubModel,
                            holder: holder,
                            isLoggedIn: sessionStore.isLoggedIn,
                            accountRevision: upHubAccountRevision,
                            layoutMode: runtimeSettings.dynamicFeedLayoutMode,
                            usesSplitTwoColumn: usesSplitTwoColumn,
                            selectedUP: $selectedUP,
                            onSelectUP: { owner in
                                if usesSplitTwoColumn {
                                    selectedUP = owner
                                } else {
                                    filterFeedByUP(owner)
                                }
                            },
                            onFilterByUP: filterFeedByUP,
                            onClearSelectedUP: clearSelectedUPFilter,
                            titleState: titleState)
                    } else if let viewModel = holder.viewModel, let activeUP = selectedUP {
                        let headerItem =
                            upHubModel.sections.item(forMID: activeUP.mid)
                            ?? DynamicTopUploaderStripItem(owner: activeUP, liveRoom: nil, hasUpdate: false)
                        DynamicFeedScreenContent(
                            api: api, viewModel: viewModel,
                            topUploaderStripViewModel: holder.topUploaderStripViewModel ?? viewModel,
                            isLoggedIn: sessionStore.isLoggedIn, layoutMode: runtimeSettings.dynamicFeedLayoutMode,
                            selectedUP: activeUP, onChooseUP: { selectedUP = nil },
                            onFilterByUP: filterFeedByUP, onClearSelectedUP: clearSelectedUPFilter,
                            titleState: titleState,
                            showsTopUploaderStrip: false,
                            showsSelectedUPBanner: false,
                            embeddedHeader: AnyView(
                                DynamicUPSelectedHeaderCard(
                                    item: headerItem,
                                    usesGroupedSurface: runtimeSettings.dynamicFeedLayoutMode.usesMultiColumnFeed,
                                    onReturnToUPList: returnToUPList)
                                .padding(.top, 2)
                                .padding(.bottom, 10)
                            ))
                        .task(id: DynamicUPHubLoadKey(isLoggedIn: sessionStore.isLoggedIn, accountRevision: upHubAccountRevision)) {
                            await upHubModel.loadIfNeeded(isLoggedIn: sessionStore.isLoggedIn)
                        }
                    } else {
                        DynamicInitialFeedContent(
                            isLoggedIn: sessionStore.isLoggedIn, layoutMode: runtimeSettings.dynamicFeedLayoutMode)
                    }
                }
            } else if let viewModel = holder.viewModel {
                DynamicFeedScreenContent(
                    api: api, viewModel: viewModel,
                    topUploaderStripViewModel: holder.topUploaderStripViewModel ?? viewModel,
                    isLoggedIn: sessionStore.isLoggedIn, layoutMode: runtimeSettings.dynamicFeedLayoutMode,
                    selectedUP: selectedFeed == .up ? selectedUP : nil, onChooseUP: { showsUPSelector = true },
                    onFilterByUP: filterFeedByUP, onClearSelectedUP: clearSelectedUPFilter,
                    titleState: titleState)
            } else {
                DynamicInitialFeedContent(
                    isLoggedIn: sessionStore.isLoggedIn, layoutMode: runtimeSettings.dynamicFeedLayoutMode)
            }
        }.contentMargins(.top, usesRootNavigationToolbar ? 12 : 0, for: .scrollContent).safeAreaInset(
            edge: .top, spacing: usesRootNavigationToolbar ? 0 : 12
        ) {
            if !usesRootNavigationToolbar {
                DynamicTopBar(
                    titleState: titleState, kinds: visibleFeedKinds, currentKind: selectedFeed,
                    layoutMode: runtimeSettings.dynamicFeedLayoutMode, visibleLayoutModes: visibleLayoutModes,
                    onSelect: { selectedFeed = $0 },
                    onSelectLayoutMode: { libraryStore.setDynamicFeedLayoutMode($0) },
                    onSetLayoutModeVisible: { libraryStore.setDynamicFeedLayoutMode($0, isVisible: $1) })
            }
        }.safeAreaBar(edge: .top, spacing: 0) {
            if usesDuoVerticalInnerOverlayFeedSwitcher {
                ZStack {
                    HStack {
                        if let switcher = rootHiddenPageSwitcher {
                            RootHiddenPageTitleSwitcherMenu(
                                title: floatingTitle, state: titleState, switcher: switcher)
                        } else {
                            FeedScrolledToolbarTitle(
                                title: floatingTitle, accessibilityID: "dynamic.feed.title", state: titleState)
                        }
                        Spacer()
                    }
                    .padding(.leading, AdaptiveLayoutPolicy.expandedHorizontalInset)
                    dynamicFeedSwitcherControl(wrapsInGlassCapsule: true)
                }
                .frame(maxWidth: .infinity, minHeight: HomeTopBarAvatarLayoutPolicy.glassDiameter)
                .padding(.top, 4)
                .padding(.bottom, 4)
            }
        }.toolbarVisibility(
            usesRootNavigationToolbar ? .visible : (isRootTabContent ? .hidden : .visible), for: .navigationBar
        ).toolbarTitleDisplayMode(.inline).rootFloatingFeedTitle(
            floatingTitle, state: titleState, accessibilityID: "dynamic.feed.title",
            isEnabled: usesRootNavigationToolbar && !usesDuoVerticalInnerOverlayFeedSwitcher
        ).toolbar {
            if usesPadInlineFeedSwitcher {
                ToolbarItem(placement: .principal) {
                    dynamicFeedSwitcherControl(wrapsInGlassCapsule: false)
                }
                .sharedBackgroundVisibility(.hidden)
            }
            if usesRootNavigationToolbar && visibleLayoutModes.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    DynamicLayoutModeMenu(
                        layoutMode: runtimeSettings.dynamicFeedLayoutMode, visibleModes: visibleLayoutModes,
                        usesGlassCircle: false, onSelect: { libraryStore.setDynamicFeedLayoutMode($0) },
                        onSetModeVisible: { libraryStore.setDynamicFeedLayoutMode($0, isVisible: $1) })
                }
            }
            if usesRootNavigationToolbar && visibleFeedKinds.count > 1 && !usesTopSegmentedSwitcher {
                ToolbarItem(placement: .topBarTrailing) {
                    DynamicFeedKindMenu(
                        kinds: visibleFeedKinds, current: selectedFeed, usesGlassCircle: false,
                        onSelect: { selectedFeed = $0 })
                }
            }
        }.onChange(of: selectedFeed) { _, _ in
            titleState.reset()
        }.onChange(of: runtimeSettings.visibleDynamicFeedKinds) { _, kinds in
            guard !kinds.contains(selectedFeed) else { return }
            showsUPSelector = false
            selectedUP = nil
            selectedFeed = kinds.first ?? .all
        }.task(id: DynamicFeedQuery(kind: selectedFeed, hostMID: selectedUP?.mid)) {
            await Task.yield()
            guard !Task.isCancelled, selectedFeed != .up || selectedUP != nil else { return }
            holder.selectFeed(
                selectedFeed, hostMID: selectedFeed == .up ? selectedUP?.mid : nil, api: api,
                libraryStore: libraryStore, sessionStore: sessionStore)
        }.onChange(
            of: DynamicFeedAccountContext(
                mainCredentialVersion: sessionStore.playbackCredentialVersion,
                dynamicFeedCredentialVersion: sessionStore.dynamicFeedAccountCredentialVersion,
                multiAccountEnabled: libraryStore.multiAccountEnabled)
        ) { _, _ in
            showsUPSelector = false
            selectedUP = nil
            selectedFeed = visibleFeedKinds.first ?? .all
            holder.reconfigure(api: api, libraryStore: libraryStore, sessionStore: sessionStore)
            upHubModel.resetForAccountChange()
            upHubAccountRevision &+= 1
        }.sheet(isPresented: $showsUPSelector) {
            DynamicUPSelector(
                api: api, recentOwners: holder.topUploaderStripViewModel?.topUploaderStripItems.map(\.owner) ?? []
            ) { selectedUP = $0 }.softTopScrollEdgeContainer()
        }
    }
    private func dynamicFeedSwitcherControl(wrapsInGlassCapsule: Bool) -> some View {
        PadSegmentedSwitcherControl(
            selection: selectedFeed,
            options: visibleFeedKinds,
            title: { $0.title },
            systemImage: { $0.systemImage },
            optionAccessibilityIdentifier: { "dynamic.feed.\($0.rawValue)" },
            accessibilityLabel: "切换动态选项",
            accessibilityIdentifier: "dynamic.feedPicker",
            wrapsInGlassCapsule: wrapsInGlassCapsule,
            onSelect: { selectedFeed = $0 })
    }
    private func filterFeedByUP(_ owner: VideoOwner) {
        guard owner.mid > 0 else { return }
        selectedUP = owner
        selectedFeed = .up
        AccessibilityNotification.Announcement("已切换为查看 \(owner.name) 的动态").post()
    }
    private func returnToUPList() {
        selectedUP = nil
        AccessibilityNotification.Announcement("已返回 UP 主列表").post()
    }
    private func clearSelectedUPFilter() {
        selectedUP = nil
        selectedFeed = visibleFeedKinds.first(where: { $0 != .up }) ?? visibleFeedKinds.first ?? .all
        AccessibilityNotification.Announcement("已返回全部动态").post()
    }
}

private struct DynamicFeedAccountContext: Equatable {
    let mainCredentialVersion, dynamicFeedCredentialVersion: Int
    let multiAccountEnabled: Bool
}

extension View {
    @ViewBuilder func dynamicLoadMoreTask<ID: Equatable>(if condition: Bool, id: ID, action: @escaping () async -> Void)
        -> some View
    { if condition { task(id: id) { await action() } } else { self } }
}

// MARK: - Top Bar & Menus

nonisolated enum DynamicTopBarLayoutPolicy {
    static func usesPadInlineFeedSwitcher(
        userInterfaceIdiom: UIUserInterfaceIdiom,
        isDuoUnfoldedInnerDisplay: Bool = false,
        usesDuoVerticalBar: Bool,
        usesRootNavigationToolbar: Bool,
        visibleFeedKindsCount: Int
    ) -> Bool {
        usesRootNavigationToolbar && visibleFeedKindsCount > 1
            && HomeTopBarLayoutPolicy.usesPadInlinePageToolbar(
                userInterfaceIdiom: userInterfaceIdiom,
                isDuoUnfoldedInnerDisplay: isDuoUnfoldedInnerDisplay,
                usesDuoVerticalBar: usesDuoVerticalBar)
    }

    static func usesDuoVerticalInnerOverlayFeedSwitcher(
        isDuoUnfoldedInnerDisplay: Bool,
        usesDuoVerticalBar: Bool,
        usesRootNavigationToolbar: Bool,
        visibleFeedKindsCount: Int
    ) -> Bool {
        usesRootNavigationToolbar && visibleFeedKindsCount > 1
            && HomeTopBarLayoutPolicy.usesDuoVerticalInnerOverlayPageSwitcher(
                isDuoUnfoldedInnerDisplay: isDuoUnfoldedInnerDisplay,
                usesDuoVerticalBar: usesDuoVerticalBar)
    }

    static func floatingTitle(
        for selectedFeed: DynamicFeedKind,
        usesTopSegmentedSwitcher: Bool
    ) -> String {
        usesTopSegmentedSwitcher ? AppTab.dynamic.title : selectedFeed.pageTitle
    }
}

struct DynamicTopBar: View {
    private static let controlHeight: CGFloat = 44
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var titleState: FeedChromeTitleState
    let kinds: [DynamicFeedKind]
    let currentKind: DynamicFeedKind
    var layoutMode: DynamicFeedLayoutMode = LibraryStore.defaultDynamicFeedLayoutMode
    var visibleLayoutModes: [DynamicFeedLayoutMode] = DynamicFeedLayoutMode.defaultOrder
    let onSelect: (DynamicFeedKind) -> Void
    var onSelectLayoutMode: ((DynamicFeedLayoutMode) -> Void)?
    var onSetLayoutModeVisible: ((DynamicFeedLayoutMode, Bool) -> Void)?
    var body: some View {
        HStack(spacing: 10) {
            if titleState.progress <= 0.9 {
                let progress = titleState.progress
                Text(currentKind.pageTitle).appTypography(.pageTitle, fallback: .largeTitle.bold()).foregroundStyle(
                    .primary
                ).lineLimit(1).minimumScaleFactor(0.75).fixedSize(horizontal: true, vertical: false).offset(
                    y: reduceMotion ? 0 : -progress * FeedChromeTitleState.slideDistance
                ).opacity(1 - progress).accessibilityIdentifier("dynamic.feed.title").accessibilityAddTraits(.isHeader)
                    .allowsHitTesting(false)
            }
            Spacer(minLength: 8)
            if let onSelectLayoutMode, visibleLayoutModes.count > 1 {
                DynamicLayoutModeMenu(
                    layoutMode: layoutMode, visibleModes: visibleLayoutModes, usesGlassCircle: true,
                    onSelect: onSelectLayoutMode, onSetModeVisible: onSetLayoutModeVisible)
            }
            if kinds.count > 1 {
                DynamicFeedKindMenu(kinds: kinds, current: currentKind, usesGlassCircle: true, onSelect: onSelect)
            }
        }.padding(.horizontal, 16).frame(height: Self.controlHeight).frame(maxWidth: .infinity)
    }
}

private struct DynamicLayoutModeMenu: View {
    let layoutMode: DynamicFeedLayoutMode
    var visibleModes: [DynamicFeedLayoutMode] = DynamicFeedLayoutMode.defaultOrder
    let usesGlassCircle: Bool
    let onSelect: (DynamicFeedLayoutMode) -> Void
    var onSetModeVisible: ((DynamicFeedLayoutMode, Bool) -> Void)?
    @ViewBuilder var body: some View {
        let menu = Menu {
            Picker(
                "信息流布局",
                selection: Binding(
                    get: { layoutMode },
                    set: {
                        if $0 != layoutMode {
                            Haptics.light()
                            onSelect($0)
                        }
                    })
            ) {
                ForEach(visibleModes) { mode in
                    Label(mode.title, systemImage: mode.systemImage).tag(mode)
                }
            }
            if let onSetModeVisible {
                Divider()
                Menu("显示/隐藏样式", systemImage: "eye.slash") {
                    ForEach(DynamicFeedLayoutMode.defaultOrder) { mode in
                        let isVisible = visibleModes.contains(mode)
                        Button {
                            onSetModeVisible(mode, !isVisible)
                        } label: {
                            Label(mode.title, systemImage: isVisible ? "checkmark" : mode.systemImage)
                        }
                        .disabled(isVisible && visibleModes.count <= 1)
                    }
                }
            }
        } label: {
            if usesGlassCircle {
                Image(systemName: layoutMode.systemImage).frame(width: 44, height: 44)
            } else {
                Image(systemName: layoutMode.systemImage)
            }
        }.tint(.primary).foregroundStyle(.primary).accessibilityLabel("切换信息流布局").accessibilityValue(layoutMode.title)
            .accessibilityIdentifier("dynamic.layoutMode.toggle")
        if usesGlassCircle { menu.biliGlassEffect(interactive: true, in: Circle()) } else { menu }
    }
}

private struct DynamicFeedKindMenu: View {
    let kinds: [DynamicFeedKind]
    let current: DynamicFeedKind
    let usesGlassCircle: Bool
    let onSelect: (DynamicFeedKind) -> Void
    @ViewBuilder var body: some View {
        let menu = Menu {
            Picker(
                "切换动态选项",
                selection: Binding(
                    get: { current },
                    set: {
                        if $0 != current {
                            Haptics.light()
                            onSelect($0)
                        }
                    })
            ) {
                ForEach(kinds, id: \.self) { kind in Label(kind.title, systemImage: kind.systemImage).tag(kind) }
            }
        } label: {
            if usesGlassCircle {
                Image(systemName: current.systemImage).frame(width: 44, height: 44)
            } else {
                Image(systemName: current.systemImage)
            }
        }.tint(.primary).foregroundStyle(.primary).accessibilityLabel("切换动态选项").accessibilityValue(current.title)
            .accessibilityIdentifier("dynamic.feedPicker")
        if usesGlassCircle { menu.biliGlassEffect(interactive: true, in: Circle()) } else { menu }
    }
}

// MARK: - Followed Live Strip

nonisolated enum DynamicLiveStripPresentationPolicy {
    static let keepsTapNavigationWithContextFilter = true
    static let usesDotAndTextLiveBadge = true
    static let upSelectorRowMinimumHeight: CGFloat = 44

    static func itemWidth(isAccessibilitySize: Bool) -> CGFloat {
        isAccessibilitySize ? 86 : 64
    }

    static func nameLineLimit(isAccessibilitySize: Bool) -> Int {
        isAccessibilitySize ? 2 : 1
    }
}

nonisolated struct DynamicTopUploaderStripItem: Identifiable, Hashable, Sendable {
    let owner: VideoOwner
    let liveRoom: LiveRoom?
    var hasUpdate: Bool = false
    var id: String {
        if owner.mid > 0 { return "up-\(owner.mid)" }
        if let liveRoom { return "live-\(liveRoom.roomID)" }
        return "up-\(owner.name)"
    }
    var isLive: Bool { liveRoom != nil }
}

private struct FollowedLivePressStyle: ButtonStyle {
    var onPressBegan: (() -> Void)? = nil
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, isPressed in
                if isPressed { onPressBegan?() }
            }
    }
}

struct FollowedLiveStrip: View {
    let items: [DynamicTopUploaderStripItem]
    let isLoading: Bool
    var title = "最常访问"
    var isLoadingMore = false
    var onLoadMore: (() -> Void)?
    var onFilterByUP: ((VideoOwner) -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openLiveRoomAction) private var openLiveRoom
    @Environment(\.prewarmLiveRoomAction) private var prewarmLiveRoom
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    var body: some View {
        let stripTransition: AnyTransition =
            reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top))
        if !items.isEmpty || isLoading {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).appTypography(.homeCardAuthor, fallback: .footnote.weight(.semibold)).foregroundStyle(
                    CommentPalette.authorName
                ).accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        if items.isEmpty {
                            SkeletonLoadingContainer {
                                HStack(spacing: 10) {
                                    ForEach(0..<10, id: \.self) { _ in
                                        VStack(spacing: 5) {
                                            SkeletonBlock(width: 48, height: 48, shape: .circle)
                                            SkeletonBlock(width: 42, height: 10, shape: .capsule)
                                        }.frame(width: DynamicLiveStripPresentationPolicy.itemWidth(isAccessibilitySize: false))
                                    }
                                }
                            }.accessibilityElement(children: .ignore).accessibilityLabel("正在加载\(title)")
                        } else {
                            ForEach(items) { item in stripItemLink(item) }
                            if let onLoadMore {
                                Button(action: onLoadMore) {
                                    if isLoadingMore {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Text("更多").font(.footnote.weight(.medium))
                                    }
                                }.frame(minWidth: 44, minHeight: 44).disabled(isLoadingMore).accessibilityLabel(
                                    "加载更多关注直播")
                            }
                        }
                    }
                }.scrollIndicators(.hidden).scrollClipDisabled()
            }.padding(.bottom, 10).transition(stripTransition)
        }
    }
    @ViewBuilder private func stripItemLink(_ item: DynamicTopUploaderStripItem) -> some View {
        let avatar = FollowedLiveAvatar(item: item)
        let baseLink = Group {
            if let liveRoom = item.liveRoom {
                let pressStyle = FollowedLivePressStyle(onPressBegan: { prewarmLiveRoom?(liveRoom) })
                if let openLiveRoom {
                    Button {
                        Haptics.light()
                        openLiveRoom(liveRoom)
                    } label: {
                        avatar
                    }.buttonStyle(pressStyle)
                } else {
                    NavigationLink(value: liveRoom) { avatar }.buttonStyle(pressStyle)
                }
            } else if item.owner.mid > 0 {
                VideoOwnerRouteLink(owner: item.owner) { avatar }
            } else {
                avatar
            }
        }
        if item.owner.mid > 0 || item.liveRoom != nil {
            baseLink.contextMenu {
                if let onFilterByUP, item.owner.mid > 0 {
                    Button {
                        Haptics.light()
                        onFilterByUP(item.owner)
                    } label: {
                        Label("只看 TA 的动态", systemImage: "line.3.horizontal.decrease.circle")
                    }
                }
                if item.owner.mid > 0, let openVideoOwnerRoute {
                    Button {
                        Haptics.light()
                        openVideoOwnerRoute(item.owner)
                    } label: {
                        Label("进入个人空间", systemImage: "person.crop.rectangle")
                    }
                }
                if let liveRoom = item.liveRoom, let openLiveRoom {
                    Button {
                        Haptics.light()
                        openLiveRoom(liveRoom)
                    } label: {
                        Label("进入直播间", systemImage: "dot.radiowaves.left.and.right")
                    }
                }
            }.accessibilityActions {
                if let onFilterByUP, item.owner.mid > 0 {
                    Button("只看 \(item.owner.name) 的动态") { onFilterByUP(item.owner) }
                }
            }
        } else {
            baseLink
        }
    }
}

private struct FollowedLiveAvatar: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let item: DynamicTopUploaderStripItem
    private var anchorName: String {
        let trimmed = item.owner.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "UP 主" : trimmed
    }
    private var forcesHighContrastBadge: Bool { colorSchemeContrast == .increased || reduceTransparency }
    var body: some View {
        let itemWidth = DynamicLiveStripPresentationPolicy.itemWidth(
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
        let lineLimit = DynamicLiveStripPresentationPolicy.nameLineLimit(
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
        VStack(spacing: 6) {
            ZStack(alignment: .bottom) {
                AvatarRemoteImage(urlString: item.owner.face, pixelSize: 96) {
                    Image(systemName: "person.crop.circle.fill").font(.system(size: 44)).foregroundStyle(.tertiary)
                }.frame(width: 48, height: 48).clipShape(Circle()).overlay {
                    Circle().stroke(
                        item.isLive ? appTintFillColor : Color(.separator).opacity(0.32),
                        lineWidth: item.isLive ? 2 : 0.75)
                }
                if item.isLive {
                    HStack(spacing: 3) {
                        Circle().fill(Color(uiColor: AccountMessagePresentationPolicy.unreadBadgeBackgroundUIColor()))
                            .frame(width: 5.5, height: 5.5).overlay {
                                Circle().stroke(.white.opacity(0.75), lineWidth: 0.75)
                            }
                        Text("直播中").font(.caption2.weight(.bold)).foregroundStyle(.white)
                    }.padding(.horizontal, 6).padding(.vertical, 2).background(
                        Color.black.opacity(
                            VideoCoverLegibilityPolicy.resolvedCapsuleBackingOpacity(
                                forcesHighContrast: forcesHighContrastBadge)),
                        in: Capsule()
                    ).overlay {
                        Capsule().strokeBorder(
                            Color.white.opacity(
                                VideoCoverLegibilityPolicy.resolvedCapsuleStrokeOpacity(
                                    forcesHighContrast: forcesHighContrastBadge)),
                            lineWidth: forcesHighContrastBadge ? 0.8 : 0.5)
                    }.offset(y: 6)
                }
            }.padding(.bottom, item.isLive ? 4 : 0)
            Text(anchorName).appTypography(.compactAuthor, fallback: .caption2.weight(.semibold)).foregroundStyle(
                .primary
            ).lineLimit(lineLimit).multilineTextAlignment(.center).frame(width: max(itemWidth - 2, 60))
        }.frame(width: itemWidth).accessibilityElement(children: .combine).accessibilityLabel(
            item.isLive ? "\(anchorName) 正在直播" : anchorName)
    }
}

// MARK: - UP Selector

struct DynamicUPSelector: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: DynamicUPSelectionModel
    @State private var searchText = ""
    let select: (VideoOwner) -> Void
    init(api: BiliAPIClient, recentOwners: [VideoOwner], select: @escaping (VideoOwner) -> Void) {
        _model = StateObject(wrappedValue: DynamicUPSelectionModel(api: api, recentOwners: recentOwners))
        self.select = select
    }
    var body: some View {
        let searching = !model.searchQuery.isEmpty
        let loading = searching ? model.isSearching : model.isLoading
        let error = searching ? model.searchErrorMessage : model.errorMessage
        let hasMore = searching ? model.searchHasMore : model.hasMore
        let displayedOwners = searching ? model.searchOwners : model.owners
        NavigationStack {
            List {
                ForEach(displayedOwners, id: \.mid) { owner in
                    Button {
                        Haptics.light()
                        select(owner)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            AvatarRemoteImage(urlString: owner.face, pixelSize: 96) {
                                Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
                            }.frame(width: 40, height: 40).clipShape(Circle())
                            Text(owner.name).foregroundStyle(.primary).lineLimit(2)
                            Spacer(minLength: 0)
                        }.frame(minHeight: DynamicLiveStripPresentationPolicy.upSelectorRowMinimumHeight)
                            .contentShape(Rectangle())
                    }.accessibilityIdentifier("dynamic.up.select.\(owner.mid)")
                }
                if loading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(searching ? "正在搜索已关注 UP 主" : "正在加载关注列表").font(.footnote).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, minHeight: 44)
                } else {
                    if let error {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                .accessibilityHidden(true)
                            Text(error).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                        }.padding(.vertical, 4)
                    }
                    if hasMore || error != nil {
                        Button {
                            Haptics.light()
                            Task { if searching { await model.loadSearch() } else { await model.loadMore() } }
                        } label: {
                            Label(
                                error != nil ? "重新加载" : (searching ? "加载更多搜索结果" : "加载更多关注的 UP"),
                                systemImage: error != nil ? "arrow.clockwise" : "chevron.down"
                            ).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 36)
                        }.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(appTintColor)
                            .frame(minHeight: 44).listRowSeparator(.hidden)
                    }
                }
            }.overlay {
                if !loading, error == nil, displayedOwners.isEmpty {
                    if searching {
                        ContentUnavailableView.search(text: model.searchQuery)
                    } else {
                        ContentUnavailableView(
                            "暂无关注的 UP 主", systemImage: "person.2",
                            description: Text("关注 UP 主后，可在这里快速筛选 TA 的动态。"))
                    }
                }
            }.searchable(
                text: Binding(
                    get: { searchText },
                    set: {
                        searchText = $0
                        model.updateSearchQuery($0)
                    }), prompt: "搜索全部已关注 UP 主"
            ).navigationTitle("选择 UP 主").navigationBarTitleDisplayMode(.inline).softTopScrollEdgeContainer()
                .nativeBottomScrollEdgeBlur(isEnabled: false).toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }.tint(.primary).foregroundStyle(.primary)
                    }
                }.toolbarVisibility(.hidden, for: .bottomBar).task { await model.loadInitial() }.task(id: model.searchQuery) {
                guard !model.searchQuery.isEmpty else { return }
                guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
                await model.loadSearch()
            }
        }.appNativeNonVideoSheetSizing(kind: .detailContent, wideSizing: .form)
    }
}

@MainActor final class DynamicUPSelectionModel: ObservableObject {
    @Published private(set) var owners: [VideoOwner]
    @Published private(set) var isLoading = false
    @Published private(set) var hasMore = true
    @Published private(set) var errorMessage: String?
    @Published private(set) var searchQuery = ""
    @Published private(set) var searchOwners: [VideoOwner] = []
    @Published private(set) var isSearching = false
    @Published private(set) var searchHasMore = true
    @Published private(set) var searchErrorMessage: String?
    private let api: BiliAPIClient
    private var identity: String?
    private var loadedFollowingMIDs = Set<Int>()
    private var nextPage = 1
    private var nextSearchPage = 1
    private var searchRequestID: UUID?
    init(api: BiliAPIClient, recentOwners: [VideoOwner]) {
        self.api = api
        var seen = Set<Int>()
        owners = recentOwners.filter { $0.mid > 0 && seen.insert($0.mid).inserted }
    }
    var hasCompletedInitialLoad: Bool { identity != nil && nextPage > 1 }
    func loadInitial() async {
        guard identity == nil else { return }
        let context = await api.dynamicFeedRequestContext()
        guard !Task.isCancelled else { return }
        identity = context.cookieHeader
        if let mid = context.currentUserMID, context.isLoggedIn { _ = append([VideoOwner(mid: mid, name: "我", face: nil)]) }
        await loadMore()
    }
    func loadMore() async {
        guard !isLoading, hasMore else { return }
        if identity == nil {
            await loadInitial()
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let page = try await api.fetchDynamicFollowings(page: nextPage)
            try Task.checkCancellation()
            let context = await api.dynamicFeedRequestContext()
            guard context.cookieHeader == identity else { throw CancellationError() }
            let incomingOwners = page.list.map(\.owner)
            let newFollowingCount = incomingOwners.reduce(into: 0) { count, owner in
                if owner.mid > 0, loadedFollowingMIDs.insert(owner.mid).inserted {
                    count += 1
                }
            }
            _ = append(incomingOwners)
            hasMore =
                newFollowingCount > 0 && !page.list.isEmpty
                && (page.total > 0 ? nextPage * 50 < page.total : page.list.count == 50)
            nextPage += 1
        } catch is CancellationError { return } catch { errorMessage = error.localizedDescription }
    }
    func updateSearchQuery(_ text: String) {
        let keyword = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard keyword != searchQuery else { return }
        searchRequestID = nil
        searchQuery = keyword
        searchOwners = []
        nextSearchPage = 1
        searchHasMore = true
        searchErrorMessage = nil
        isSearching = !keyword.isEmpty
    }
    func loadSearch() async {
        guard !searchQuery.isEmpty, searchHasMore, searchRequestID == nil, !Task.isCancelled else { return }
        let keyword = searchQuery
        let requestID = UUID()
        searchRequestID = requestID
        isSearching = true
        searchErrorMessage = nil
        defer {
            if searchRequestID == requestID {
                searchRequestID = nil
                isSearching = false
            }
        }
        do {
            let context = await api.dynamicFeedRequestContext()
            guard identity == nil || context.cookieHeader == identity else { throw CancellationError() }
            guard searchRequestID == requestID, !Task.isCancelled else { return }
            let page = try await api.fetchDynamicFollowings(page: nextSearchPage, name: keyword)
            try Task.checkCancellation()
            let currentContext = await api.dynamicFeedRequestContext()
            guard currentContext.cookieHeader == context.cookieHeader, searchRequestID == requestID,
                searchQuery == keyword
            else { return }
            var seen = Set(searchOwners.map(\.mid))
            let added = page.list.map(\.owner).filter { $0.mid > 0 && seen.insert($0.mid).inserted }
            searchOwners += added
            searchHasMore =
                !added.isEmpty && !page.list.isEmpty
                && (page.total > 0 ? nextSearchPage * 50 < page.total : page.list.count == 50)
            nextSearchPage += 1
        } catch is CancellationError { return } catch {
            if searchRequestID == requestID { searchErrorMessage = error.localizedDescription }
        }
    }
    @discardableResult private func append(_ incoming: [VideoOwner]) -> Int {
        var seen = Set(owners.map(\.mid))
        let added = incoming.filter { $0.mid > 0 && seen.insert($0.mid).inserted }
        owners += added
        return added.count
    }
}
