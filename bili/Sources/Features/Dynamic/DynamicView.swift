import SwiftUI

struct DynamicView: View {
    @EnvironmentObject private var dependencies: AppDependencies

    var body: some View {
        DynamicContentRoot(
            api: dependencies.api,
            libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore
        )
    }
}

struct DynamicContentRoot: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.isRootTabContent) private var isRootTabContent
    @Environment(\.showsHiddenRootPageSwitcher) private var showsHiddenRootPageSwitcher
    let api: BiliAPIClient
    let libraryStore: LibraryStore
    @ObservedObject var sessionStore: SessionStore
    @StateObject private var runtimeSettings: DynamicRuntimeSettingsStore
    @StateObject private var holder: DynamicViewModelHolder
    @StateObject private var titleState = FeedChromeTitleState()
    @State private var selectedFeed: DynamicFeedKind
    @State private var selectedUP: VideoOwner?
    @State private var showsUPSelector = false

    init(api: BiliAPIClient, libraryStore: LibraryStore, sessionStore: SessionStore) {
        self.api = api
        self.libraryStore = libraryStore
        self.sessionStore = sessionStore
        _runtimeSettings = StateObject(wrappedValue: DynamicRuntimeSettingsStore(libraryStore: libraryStore))
        _holder = StateObject(
            wrappedValue: DynamicViewModelHolder(
                api: api,
                libraryStore: libraryStore,
                sessionStore: sessionStore
            )
        )
        _selectedFeed = State(initialValue: libraryStore.visibleDynamicFeedKinds.first ?? .all)
    }

    private var visibleFeedKinds: [DynamicFeedKind] {
        runtimeSettings.visibleDynamicFeedKinds
    }

    private var usesRootNavigationToolbar: Bool {
        isRootTabContent
    }

    var body: some View {
        Group {
            if selectedFeed == .up, selectedUP == nil {
                GeometryReader { proxy in
                    let safeSize = AdaptiveLayoutPolicy.safeContentSize(for: proxy)
                    let trailingChromeClearance = AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: proxy)
                    let metrics = DynamicFeedLayoutGeometry.resolve(
                        containerSize: safeSize,
                        horizontalSizeClass: horizontalSizeClass,
                        layoutMode: runtimeSettings.dynamicFeedLayoutMode
                    )

                    ScrollView {
                        VStack(spacing: 0) {
                            if let strip = holder.topUploaderStripViewModel {
                                FollowedLiveStrip(items: strip.topUploaderStripItems, isLoading: strip.isTopUploaderStripLoading)
                            }
                            ContentUnavailableView {
                                Label("选择 UP 主", systemImage: "person.crop.circle")
                            } description: {
                                Text(sessionStore.isLoggedIn ? "选择一个 UP 主，查看 TA 的动态。" : "登录后可选择 UP 主查看动态。")
                            } actions: {
                                Button("选择 UP 主") { showsUPSelector = true }
                                    .disabled(!sessionStore.isLoggedIn)
                            }
                        }
                        .adaptiveCenteredFeedContainer(
                            maxWidth: nil,
                            fixedWidth: metrics.contentWidth,
                            horizontalInset: metrics.horizontalInset,
                            trailingChromeClearance: trailingChromeClearance
                        )
                    }
                    .modifier(DynamicAdaptiveBottomPadding(isRegularWidth: horizontalSizeClass == .regular))
                    .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)
                    .task { holder.topUploaderStripViewModel?.loadTopUploaderStripIfNeeded() }
                }
            } else if let viewModel = holder.viewModel {
                DynamicFeedScreenContent(
                    api: api,
                    viewModel: viewModel,
                    topUploaderStripViewModel: holder.topUploaderStripViewModel ?? viewModel,
                    isLoggedIn: sessionStore.isLoggedIn,
                    layoutMode: runtimeSettings.dynamicFeedLayoutMode,
                    selectedUP: selectedFeed == .up ? selectedUP : nil,
                    onChooseUP: { showsUPSelector = true },
                    titleState: titleState
                )
            } else {
                DynamicInitialFeedContent(
                    isLoggedIn: sessionStore.isLoggedIn,
                    layoutMode: runtimeSettings.dynamicFeedLayoutMode
                )
            }
        }
        .contentMargins(.top, usesRootNavigationToolbar ? 12 : 0, for: .scrollContent)
        .safeAreaInset(edge: .top, spacing: usesRootNavigationToolbar ? 0 : 12) {
            if !usesRootNavigationToolbar {
                DynamicTopBar(
                    titleState: titleState,
                    kinds: visibleFeedKinds,
                    currentKind: selectedFeed,
                    layoutMode: runtimeSettings.dynamicFeedLayoutMode,
                    onSelect: { selectedFeed = $0 },
                    onSelectLayoutMode: { libraryStore.setDynamicFeedLayoutMode($0) }
                )
            }
        }
        .toolbarVisibility(
            usesRootNavigationToolbar ? .visible : (isRootTabContent ? .hidden : .visible),
            for: .navigationBar
        )
        .toolbarTitleDisplayMode(.inline)
        .rootFloatingFeedTitle(
            selectedFeed.pageTitle,
            state: titleState,
            accessibilityID: "dynamic.feed.title",
            isEnabled: usesRootNavigationToolbar
        )
        .toolbar {
            if usesRootNavigationToolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker(
                            "信息流布局",
                            selection: Binding(
                                get: { runtimeSettings.dynamicFeedLayoutMode },
                                set: { libraryStore.setDynamicFeedLayoutMode($0) }
                            )
                        ) {
                            ForEach(DynamicFeedLayoutMode.allCases) { mode in
                                Label(mode.title, systemImage: mode.systemImage)
                                    .tag(mode)
                            }
                        }
                    } label: {
                        Image(systemName: runtimeSettings.dynamicFeedLayoutMode.systemImage)
                    }
                    .tint(.primary)
                    .accessibilityLabel("切换信息流布局")
                    .accessibilityValue(runtimeSettings.dynamicFeedLayoutMode.title)
                    .accessibilityIdentifier("dynamic.layoutMode.toggle")
                }
            }
            if usesRootNavigationToolbar && visibleFeedKinds.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker(
                            "切换动态选项",
                            selection: $selectedFeed
                        ) {
                            ForEach(visibleFeedKinds, id: \.self) { kind in
                                Label(kind.title, systemImage: kind.systemImage)
                                    .tag(kind)
                            }
                        }
                    } label: {
                        Image(systemName: selectedFeed.systemImage)
                    }
                    .tint(.primary)
                    .accessibilityLabel("切换动态选项")
                    .accessibilityValue(selectedFeed.title)
                    .accessibilityIdentifier("dynamic.feedPicker")
                }
            }
        }
        .onChange(of: selectedFeed) { _, kind in
            titleState.reset()
            if kind == .up, selectedUP == nil {
                if sessionStore.isLoggedIn { showsUPSelector = true }
            }
        }
        .onChange(of: runtimeSettings.visibleDynamicFeedKinds) { _, kinds in
            guard !kinds.contains(selectedFeed) else { return }
            showsUPSelector = false
            selectedUP = nil
            selectedFeed = kinds.first ?? .all
        }
        .onAppear {
            // With a single configured kind there is no segment tap to enter the
            // UP selection, so offer the sheet once when the page appears.
            guard visibleFeedKinds.count <= 1, selectedFeed == .up, selectedUP == nil,
                  sessionStore.isLoggedIn else { return }
            showsUPSelector = true
        }
        .task(id: DynamicFeedQuery(kind: selectedFeed, hostMID: selectedUP?.mid)) {
            // Commit the control's selection before updating the feed subtree.
            // A newer selection cancels this activation without a fixed delay.
            await Task.yield()
            guard !Task.isCancelled, selectedFeed != .up || selectedUP != nil else { return }
            selectFeed(selectedFeed)
        }
        .onChange(of: DynamicFeedAccountContext(
            mainCredentialVersion: sessionStore.playbackCredentialVersion,
            dynamicFeedCredentialVersion: sessionStore.dynamicFeedAccountCredentialVersion,
            multiAccountEnabled: libraryStore.multiAccountEnabled
        )) { _, _ in
            resetFeeds()
        }
        .sheet(isPresented: $showsUPSelector) {
            DynamicUPSelector(api: api, recentOwners: holder.topUploaderStripViewModel?.topUploaderStripItems.map(\.owner) ?? []) { owner in
                selectedUP = owner
            }
            .softTopScrollEdgeContainer()
        }
    }

    private func selectFeed(_ kind: DynamicFeedKind) {
        holder.selectFeed(kind, hostMID: kind == .up ? selectedUP?.mid : nil,
                          api: api, libraryStore: libraryStore, sessionStore: sessionStore)
    }

    private func resetFeeds() {
        showsUPSelector = false
        selectedUP = nil
        selectedFeed = visibleFeedKinds.first ?? .all
        holder.reconfigure(api: api, libraryStore: libraryStore, sessionStore: sessionStore)
    }
}

private struct DynamicFeedAccountContext: Equatable {
    let mainCredentialVersion: Int
    let dynamicFeedCredentialVersion: Int
    let multiAccountEnabled: Bool
}

extension View {
    @ViewBuilder
    func dynamicLoadMoreTask<ID: Equatable>(
        if condition: Bool,
        id: ID,
        action: @escaping () async -> Void
    ) -> some View {
        if condition {
            task(id: id) {
                await action()
            }
        } else {
            self
        }
    }
}
