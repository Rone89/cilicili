import SwiftUI

struct DynamicFeedScrollContent: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var refreshRequestID = 0
    let api: BiliAPIClient
    @ObservedObject var viewModel: DynamicViewModel
    var topUploaderStripViewModel: DynamicViewModel? = nil
    let isLoggedIn: Bool
    let contentWidth: CGFloat
    let horizontalInset: CGFloat
    var trailingChromeClearance: CGFloat = 0
    var layoutMode: DynamicFeedLayoutMode = LibraryStore.defaultDynamicFeedLayoutMode
    var waterfallColumnCount: Int = 2
    var selectedUP: VideoOwner? = nil
    var onChooseUP: (() -> Void)? = nil
    var titleState: FeedChromeTitleState? = nil

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                DynamicFeedBodyContent(
                    api: api,
                    viewModel: viewModel,
                    topUploaderStripViewModel: topUploaderStripViewModel ?? viewModel,
                    isLoggedIn: isLoggedIn,
                    contentWidth: contentWidth,
                    layoutMode: layoutMode,
                    waterfallColumnCount: waterfallColumnCount,
                    selectedUP: selectedUP, onChooseUP: onChooseUP
                )
                .adaptiveCenteredFeedContainer(
                    maxWidth: nil,
                    fixedWidth: contentWidth,
                    horizontalInset: horizontalInset,
                    trailingChromeClearance: trailingChromeClearance
                )
                .padding(.bottom, 18)
            }
            .background {
                NativeFeedRefreshControlTrigger(requestID: refreshRequestID, action: refreshFromNativePull)
                    .frame(width: 0, height: 0)
            }
        }
        .modifier(DynamicAdaptiveBottomPadding(isRegularWidth: horizontalSizeClass == .regular))
        .environment(\.dynamicArticleFeedContext, viewModel.feedKind == .article)
        .modifier(DynamicFeedScrollRestoration(
            viewModel: viewModel,
            canRefresh: isLoggedIn && !viewModel.isRefreshing,
            isRefreshing: viewModel.isRefreshing,
            titleState: titleState,
            refresh: { refreshRequestID &+= 1 }
        ))
        .contentMargins(.top, 0, for: .scrollContent)
        .scrollBounceBehavior(.always, axes: .vertical)
        .defersRemoteImageLoadsDuringFastScroll()
        .background(
            layoutMode == .list
                ? Color(.systemBackground)
                : Color(.systemGroupedBackground)
        )
        .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)
        .task(id: DynamicFeedLoadIdentity(model: ObjectIdentifier(viewModel), isLoggedIn: isLoggedIn)) {
            if viewModel.feedKind != .all {
                topUploaderStripViewModel?.loadTopUploaderStripIfNeeded()
            }
            await viewModel.loadInitial()
        }
        .refreshable(action: refreshFromNativePull)
        .overlay {
            DynamicFeedErrorOverlay(viewModel: viewModel, isLoggedIn: isLoggedIn)
        }
        .transaction { transaction in
            if reduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }

    private func refreshFromNativePull() async {
        guard isLoggedIn, !viewModel.isRefreshing else { return }
        if viewModel.feedKind != .all {
            topUploaderStripViewModel?.refreshTopUploaderStrip()
        }
        await viewModel.refresh()
    }

}

private struct DynamicFeedBodyContent: View {
    let api: BiliAPIClient
    @ObservedObject var viewModel: DynamicViewModel
    let topUploaderStripViewModel: DynamicViewModel
    let isLoggedIn: Bool
    let contentWidth: CGFloat
    let layoutMode: DynamicFeedLayoutMode
    let waterfallColumnCount: Int
    var selectedUP: VideoOwner? = nil
    var onChooseUP: (() -> Void)? = nil

    var body: some View {
        LazyVStack(spacing: 0) {
            DynamicFeedTopUploaderStrip(viewModel: topUploaderStripViewModel, isLoggedIn: isLoggedIn)

            if let selectedUP, let onChooseUP {
                Button(action: onChooseUP) {
                    HStack {
                        Text("正在查看：\(selectedUP.name)")
                            .lineLimit(1)
                        Spacer()
                        Label("更换", systemImage: "chevron.down")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("dynamic.up.change")
            }

            if !isLoggedIn {
                DynamicLoginEmptyState()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 110)
            } else if viewModel.items.isEmpty && viewModel.state != .loaded {
                DynamicFeedSkeletonContent(
                    layoutMode: layoutMode,
                    contentWidth: contentWidth,
                    columnCount: waterfallColumnCount
                )
            } else if viewModel.items.isEmpty {
                DynamicFeedEmptyState(isVideoFeed: viewModel.feedKind == .video, feedKind: viewModel.feedKind)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 110)
                if viewModel.hasMoreItems {
                    DynamicFeedFooter(viewModel: viewModel)
                }
            } else {
                switch layoutMode {
                case .waterfall:
                    DynamicWaterfallFeedView(
                        api: api,
                        viewModel: viewModel,
                        cells: viewModel.cells,
                        contentWidth: contentWidth,
                        columnCount: waterfallColumnCount
                    )
                case .uniformGrid:
                    DynamicUniformGridFeedView(
                        api: api,
                        viewModel: viewModel,
                        cells: viewModel.cells,
                        contentWidth: contentWidth,
                        columnCount: waterfallColumnCount
                    )
                case .list:
                    DynamicFeedItemsList(
                        api: api,
                        viewModel: viewModel,
                        cells: viewModel.cells,
                        contentWidth: contentWidth
                    )
                }

                DynamicFeedFooter(viewModel: viewModel)
                    .padding(.top, 6)
            }
        }
    }
}

private struct DynamicFeedTopUploaderStrip: View {
    @ObservedObject var viewModel: DynamicViewModel
    let isLoggedIn: Bool

    var body: some View {
        FollowedLiveStrip(
            items: viewModel.topUploaderStripItems,
            isLoading: isLoggedIn && viewModel.isTopUploaderStripLoading
        )
    }
}

private struct DynamicFeedLoadIdentity: Hashable {
    let model: ObjectIdentifier
    let isLoggedIn: Bool
}

struct DynamicAdaptiveBottomPadding: ViewModifier {
    let isRegularWidth: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isRegularWidth {
            content.safeAreaPadding(.bottom, 20)
        } else {
            content.rootFloatingTabBarContentPadding()
        }
    }
}
