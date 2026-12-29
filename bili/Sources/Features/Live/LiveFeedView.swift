import Foundation
import SwiftUI
import UIKit

nonisolated extension String {
    var nilIfEmpty: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

struct LiveView: View {
    @StateObject private var holder = LiveViewModelHolder()
    @StateObject private var titleState = FeedChromeTitleState()
    var body: some View {
        LiveFeedScreenContent(holder: holder, showsNativeToolbar: true).environment(\.feedChromeTitleState, titleState)
            .contentMargins(.top, 12, for: .scrollContent)
            .rootFloatingFeedTitle(AppTab.live.title, state: titleState, accessibilityID: "live.feed.title")
            .toolbarVisibility(.visible, for: .navigationBar).toolbarTitleDisplayMode(.inline).navigationTitle("")
    }
}

nonisolated enum LiveFeedCategoryPresentation {
    static func activeCategoryLabel(selected: LiveFeedCategory?, categories: [LiveAreaGroup]) -> String? {
        guard let selected else { return nil }
        guard let group = categories.first(where: { $0.id == selected.parentID }) else { return "已选分区" }
        if selected.areaID > 0, let child = group.children.first(where: { $0.id == selected.areaID }) {
            return "\(group.name) · \(child.name)"
        }
        return group.name
    }
    static func effectiveColumnCount(baseColumnCount: Int, isAccessibilitySize: Bool) -> Int {
        isAccessibilitySize ? 1 : max(1, baseColumnCount)
    }
}

nonisolated enum LiveFeedCardPresentationPolicy {
    static let showsTopLeadingLiveBadge = true
    static let liveBadgeTitle = "直播中"
    static let categoryResetMinHitHeight: CGFloat = 44

    static func shareURL(roomID: Int) -> URL? {
        guard roomID > 0 else { return nil }
        return URL(string: "https://live.bilibili.com/\(roomID)")
    }

    static func roomIDText(roomID: Int) -> String? {
        guard roomID > 0 else { return nil }
        return String(roomID)
    }
}

struct LiveFeedScreenContent: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.padGridColumnDensity) private var padGridColumnDensity
    @EnvironmentObject private var dependencies: AppDependencies
    @ObservedObject var holder: LiveViewModelHolder
    var showsNativeToolbar = false
    var onOpenAccountManagement: (() -> Void)? = nil
    var body: some View {
        if let viewModel = holder.viewModel {
            LiveFeedView(viewModel: viewModel, showsNativeToolbar: showsNativeToolbar,
                followedViewModel: holder.followedViewModel, refreshAction: holder.refresh,
                onOpenAccountManagement: onOpenAccountManagement)
        } else {
            GeometryReader { proxy in
                let viewport = AdaptiveLayoutPolicy.viewport(for: proxy, kind: .grid)
                let metrics = liveFeedGridMetrics(
                    size: viewport.safeSize, horizontalSizeClass: horizontalSizeClass,
                    padGridColumnDensity: padGridColumnDensity, userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
                let columnCount = LiveFeedCategoryPresentation.effectiveColumnCount(
                    baseColumnCount: metrics.columnCount, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
                ScrollView {
                    LiveFeedSkeletonList(
                        columnCount: columnCount,
                        columnSpacing: metrics.columnSpacing,
                        rowSpacing: metrics.rowSpacing
                    ).adaptiveCenteredFeedContainer(
                        maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth, horizontalInset: metrics.inset,
                        trailingChromeClearance: viewport.trailingChromeClearance
                    ).padding(.bottom, 22)
                }.rootFloatingTabBarContentPadding().contentMargins(.top, 0, for: .scrollContent)
                    .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)
                    .background(Color(.systemGroupedBackground))
            }.duoCoverFullWidthContainer().task { holder.configure(api: dependencies.api) }
        }
    }
}

private func liveFeedGridMetrics(
    size: CGSize, horizontalSizeClass: UserInterfaceSizeClass?,
    padGridColumnDensity: PadGridColumnDensity = .defaultValue,
    userInterfaceIdiom: UIUserInterfaceIdiom = .unspecified
) -> (
    inset: CGFloat, columnCount: Int, columnSpacing: CGFloat, rowSpacing: CGFloat) {
    guard size.width > 0 else {
        return (
            AdaptiveLayoutPolicy.compactMediaGridHorizontalInset,
            2,
            AdaptiveLayoutPolicy.compactMediaGridColumnSpacing,
            AdaptiveLayoutPolicy.compactBorderedMediaGridRowSpacing
        )
    }
    let inset = AdaptiveLayoutPolicy.mediaGridHorizontalInset(
        for: size.width, horizontalSizeClass: horizontalSizeClass, containerHeight: size.height, adaptiveEnabled: true)
    let columnSpacing = AdaptiveLayoutPolicy.mediaGridColumnSpacing(
        for: size.width, horizontalSizeClass: horizontalSizeClass, containerHeight: size.height, isBordered: true,
        adaptiveEnabled: true)
    let rowSpacing = AdaptiveLayoutPolicy.mediaGridRowSpacing(
        for: size.width, horizontalSizeClass: horizontalSizeClass, containerHeight: size.height, isBordered: true,
        adaptiveEnabled: true)
    let columns = AdaptiveLayoutPolicy.feedGridColumnCount(
        containerWidth: size.width, containerHeight: size.height, horizontalSizeClass: horizontalSizeClass,
        horizontalInset: inset, columnSpacing: columnSpacing, adaptiveEnabled: true,
        padGridColumnDensity: padGridColumnDensity,
        userInterfaceIdiom: userInterfaceIdiom)
    return (inset, columns, columnSpacing, rowSpacing)
}

private struct LiveTitleScrollSample: Equatable {
    let offset, topInset: CGFloat
}

struct LiveFeedView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.feedChromeTitleState) private var titleState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.padGridColumnDensity) private var padGridColumnDensity
    @ObservedObject var viewModel: LiveViewModel
    var showsNativeToolbar = true
    var followedViewModel: LiveViewModel?
    var refreshAction: (() async -> Void)?
    var onOpenAccountManagement: (() -> Void)? = nil
    @State private var containerSize: CGSize = .zero
    @State private var trailingChromeClearance: CGFloat = 0
    private var gridMetrics: (inset: CGFloat, columnCount: Int, columnSpacing: CGFloat, rowSpacing: CGFloat) {
        let base = liveFeedGridMetrics(
            size: containerSize, horizontalSizeClass: horizontalSizeClass, padGridColumnDensity: padGridColumnDensity,
            userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
        return (
            base.inset,
            LiveFeedCategoryPresentation.effectiveColumnCount(
                baseColumnCount: base.columnCount, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize),
            base.columnSpacing,
            base.rowSpacing
        )
    }
    private var activeCategoryLabel: String? {
        LiveFeedCategoryPresentation.activeCategoryLabel(
            selected: viewModel.selectedCategory, categories: viewModel.categories)
    }
    var body: some View {
        ScrollViewReader { proxy in
            feed.onChange(of: viewModel.selectedCategory) { _, _ in proxy.scrollTo("live.feed.top", anchor: .top) }
        }
    }
    private var feed: some View {
        let metrics = gridMetrics
        return ScrollView {
            LazyVStack(spacing: 0) {
                Color.clear.frame(height: 0).id("live.feed.top")
                if let activeCategoryLabel {
                    HStack(spacing: 10) {
                        Label("当前分区：\(activeCategoryLabel)", systemImage: "line.3.horizontal.decrease.circle.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(softBadgeTextColor).lineLimit(1)
                        Spacer(minLength: 6)
                        Button {
                            Haptics.light()
                            viewModel.selectCategory(nil)
                        } label: {
                            HStack(spacing: 4) {
                                Text("重置")
                                Image(systemName: "xmark.circle.fill")
                            }.font(.caption.weight(.semibold)).foregroundStyle(softBadgeTextColor)
                                .padding(.horizontal, 12).frame(minHeight: 34)
                                .background(appTintColor.opacity(0.14), in: Capsule())
                                .padding(.vertical, 5).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .frame(minHeight: LiveFeedCardPresentationPolicy.categoryResetMinHitHeight)
                            .accessibilityLabel("重置直播分区为推荐")
                            .accessibilityIdentifier("live.feed.categoryReset")
                    }.padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 44).background(
                        appTintColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    ).overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(appTintColor.opacity(0.28), lineWidth: 0.75)
                    }.padding(.bottom, 12).accessibilityIdentifier("live.feed.activeCategoryBanner")
                }
                if let followedViewModel {
                    LiveFeedFollowedSection(
                        viewModel: followedViewModel,
                        onOpenAccountManagement: onOpenAccountManagement)
                }
                LiveFeedContent(
                    viewModel: viewModel, columnCount: metrics.columnCount, columnSpacing: metrics.columnSpacing,
                    rowSpacing: metrics.rowSpacing)
                LiveFeedPaginationFooter(viewModel: viewModel)
            }.adaptiveCenteredFeedContainer(
                maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth, horizontalInset: metrics.inset,
                trailingChromeClearance: trailingChromeClearance).padding(.bottom, 22)
        }.onAdaptiveViewportChange(.grid) { geometry in
            let rounded = CGSize(width: geometry.safeSize.width, height: geometry.safeSize.height.rounded(.down))
            if abs(rounded.width - containerSize.width) > 0.5 || abs(rounded.height - containerSize.height) > 0.5 {
                containerSize = rounded
            }
            if abs(trailingChromeClearance - geometry.trailingChromeClearance) > 0.5 {
                trailingChromeClearance = geometry.trailingChromeClearance
            }
        }.rootFloatingTabBarContentPadding().contentMargins(.top, 0, for: .scrollContent).onScrollGeometryChange(
            for: LiveTitleScrollSample.self) { geometry in
            LiveTitleScrollSample(
                offset: geometry.contentOffset.y + geometry.contentInsets.top, topInset: geometry.contentInsets.top)
        } action: { _, sample in
            titleState?.update(
                scrollSum: sample.offset, insetsTop: sample.topInset, isRefreshing: viewModel.isRefreshing)
        }.scrollsToTopOnRootTabReselection().duoCoverFullWidthContainer().nativeTopScrollEdgeEffect(hidesRootNavigationTitle: titleState == nil)
            .scrollBounceBehavior(.always, axes: .vertical).background(Color(.systemGroupedBackground)).toolbar {
                if showsNativeToolbar { LiveFeedToolbar(viewModel: viewModel) { Task { await refresh() } } }
            }.task(id: viewModel.selectedCategory) { await viewModel.loadInitial() }.task {
                await viewModel.loadCategories()
            }.refreshable(action: refresh).nativePullRefreshSensitivity().transaction { transaction in
                if reduceMotion {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
    }
    private func refresh() async { if let refreshAction { await refreshAction() } else { await viewModel.refresh() } }
}

private struct LiveFeedFollowedSection: View {
    @ObservedObject var viewModel: LiveViewModel
    var onOpenAccountManagement: (() -> Void)? = nil
    var body: some View {
        content.font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 4)
            .accessibilityIdentifier("live.feed.followed").task(id: viewModel.accountRevision) {
                await viewModel.loadInitial()
            }
    }
    @ViewBuilder private var content: some View {
        if viewModel.requiresLogin {
            if let onOpenAccountManagement {
                Button {
                    onOpenAccountManagement()
                } label: {
                    Label("登录查看关注直播", systemImage: "person.crop.circle").frame(minHeight: 44)
                }
            } else {
                NavigationLink(value: MineOverlayRoute.accountManagement) {
                    Label("登录查看关注直播", systemImage: "person.crop.circle").frame(minHeight: 44)
                }
            }
        } else if viewModel.rooms.isEmpty, case .failed = viewModel.state {
            Button("关注直播加载失败，点按重试") { Task { await viewModel.refresh() } }.frame(minHeight: 44)
        } else if viewModel.rooms.isEmpty, viewModel.state == .loaded {
            if viewModel.hasMore {
                Button("继续查找关注直播", action: loadMore).disabled(viewModel.isLoadingMore).frame(minHeight: 44)
            } else { Text(viewModel.emptyTitle).foregroundStyle(.secondary).padding(.vertical, 12) }
        } else {
            let items = viewModel.rooms.map { room in
                DynamicTopUploaderStripItem(
                    owner: VideoOwner(mid: room.uid ?? 0, name: room.uname, face: room.face), liveRoom: room)
            }
            FollowedLiveStrip(
                items: items, isLoading: viewModel.state == .idle || viewModel.state.isLoading, title: "关注直播",
                isLoadingMore: viewModel.isLoadingMore, onLoadMore: viewModel.hasMore ? { loadMore() } : nil)
        }
    }
    private func loadMore() { Task { await viewModel.loadMore() } }
}

struct LiveFeedToolbar: ToolbarContent {
    let viewModel: LiveViewModel
    let onRefresh: () -> Void
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            LiveCategoryToolbarButton(viewModel: viewModel)
            LiveRefreshToolbarButton(viewModel: viewModel, onRefresh: onRefresh)
        }
    }
}

private struct LiveCategoryToolbarButton: View {
    @ObservedObject var viewModel: LiveViewModel
    private var selectedTitle: String {
        guard let selected = viewModel.selectedCategory,
            let group = viewModel.categories.first(where: { $0.id == selected.parentID }) else { return "推荐" }
        return group.children.first { $0.id == selected.areaID }.map { "\(group.name)，\($0.name)" } ?? group.name
    }
    var body: some View {
        Menu {
            categoryButton("推荐", category: nil)
            if viewModel.categories.isEmpty {
                if viewModel.categoryLoadFailed {
                    Button("重试加载分区") { Task { await viewModel.loadCategories() } }
                } else { Text("正在加载分区…") }
            } else {
                Section("直播分区") { ForEach(viewModel.categories) { group in groupMenu(group) } }
            }
        } label: {
            Label("直播分类", systemImage: viewModel.selectedCategory == nil
                    ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
            ).labelStyle(.iconOnly)
        }.tint(.primary).foregroundStyle(.primary).menuOrder(.fixed).accessibilityLabel("直播分类").accessibilityValue(selectedTitle)
            .accessibilityIdentifier("live.feed.categories")
    }
    @ViewBuilder private func groupMenu(_ group: LiveAreaGroup) -> some View {
        let children = group.children.filter { $0.id > 0 }
        let category = LiveFeedCategory(parentID: group.id)
        if children.isEmpty {
            categoryButton(group.name, category: category)
        } else {
            Menu {
                categoryButton("全部\(group.name)", category: category)
                Divider()
                ForEach(children) { area in
                    categoryButton(area.name, category: LiveFeedCategory(parentID: group.id, areaID: area.id))
                }
            } label: {
                if viewModel.selectedCategory?.parentID == group.id {
                    Label(group.name, systemImage: "checkmark")
                } else { Text(group.name) }
            }
        }
    }
    private func categoryButton(_ title: String, category: LiveFeedCategory?) -> some View {
        let isSelected = viewModel.selectedCategory == category
        return Button {
            viewModel.selectCategory(category)
        } label: {
            if isSelected { Label(title, systemImage: "checkmark") } else { Text(title) }
        }.accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct LiveRefreshToolbarButton: View {
    @ObservedObject var viewModel: LiveViewModel
    let onRefresh: () -> Void
    private var isLoading: Bool { viewModel.isRefreshing || (viewModel.rooms.isEmpty && viewModel.state.isLoading) }
    var body: some View {
        Button(action: onRefresh) {
            if isLoading {
                ProgressView().controlSize(.small)
            } else { Label("刷新直播", systemImage: "arrow.clockwise").labelStyle(.iconOnly) }
        }.tint(.primary).foregroundStyle(.primary).disabled(isLoading).accessibilityLabel("刷新直播")
            .accessibilityIdentifier("live.feed.refresh")
    }
}

private struct LiveCardPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var onPressBegan: (() -> Void)? = nil
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.93 : 1)
            .scaleEffect((!reduceMotion && configuration.isPressed) ? 0.985 : 1)
            .animation(reduceMotion ? nil : .smooth(duration: 0.12), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, isPressed in
                if isPressed { onPressBegan?() }
            }
    }
}

private struct LiveRoomCardContextMenu: ViewModifier {
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    let room: LiveRoom
    func body(content: Content) -> some View {
        let shareURL = LiveFeedCardPresentationPolicy.shareURL(roomID: room.roomID)
        let roomIDText = LiveFeedCardPresentationPolicy.roomIDText(roomID: room.roomID)
        let anchorUID = room.uid ?? 0
        let anchorName = room.uname.nilIfEmpty ?? "主播"
        content.contextMenu {
            if anchorUID > 0, let openVideoOwnerRoute {
                Section {
                    Button {
                        openVideoOwnerRoute(VideoOwner(mid: anchorUID, name: anchorName, face: room.face))
                    } label: {
                        Label("查看主播空间", systemImage: "person.crop.rectangle")
                    }
                }
            }
            if shareURL != nil || roomIDText != nil {
                Section {
                    if let shareURL {
                        Button {
                            UIPasteboard.general.string = shareURL.absoluteString
                            Haptics.success()
                            AccessibilityNotification.Announcement("已复制直播间链接").post()
                        } label: {
                            Label("复制直播间链接", systemImage: "link")
                        }
                    }
                    if let roomIDText {
                        Button {
                            UIPasteboard.general.string = roomIDText
                            Haptics.success()
                            AccessibilityNotification.Announcement("已复制房间号 \(roomIDText)").post()
                        } label: {
                            Label("复制房间号", systemImage: "number")
                        }
                    }
                    if let shareURL {
                        ShareLink(item: shareURL, subject: Text(room.title.nilIfEmpty ?? "\(anchorName) 的直播间")) {
                            Label("分享直播间", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
        }
    }
}

private struct LiveFeedContent: View {
    @Environment(\.openLiveRoomAction) private var openLiveRoom
    @Environment(\.prewarmLiveRoomAction) private var prewarmLiveRoom
    @ObservedObject var viewModel: LiveViewModel
    let columnCount: Int
    var columnSpacing: CGFloat = AdaptiveLayoutPolicy.compactMediaGridColumnSpacing
    var rowSpacing: CGFloat = AdaptiveLayoutPolicy.compactBorderedMediaGridRowSpacing
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: columnSpacing), count: max(columnCount, 1))
    }
    var body: some View {
        VStack(spacing: 0) {
            if viewModel.rooms.isEmpty && (viewModel.state == .idle || viewModel.state.isLoading) {
                LiveFeedSkeletonList(
                    columnCount: columnCount, columnSpacing: columnSpacing, rowSpacing: rowSpacing
                ).allowsHitTesting(false)
            } else if viewModel.rooms.isEmpty, case .failed(let message) = viewModel.state {
                ErrorStateView(title: "直播加载失败", message: message) { Task { await viewModel.refresh() } }
                    .padding(.top, 76)
            } else if viewModel.rooms.isEmpty {
                EmptyStateView(title: viewModel.hasMore ? "本页暂无直播" : viewModel.emptyTitle, systemImage: "play.tv",
                    message: viewModel.hasMore ? "继续加载以查看后续直播间。" : "下拉刷新或稍后再来看看。"
                ).frame(maxWidth: .infinity).padding(.top, 76)
            } else {
                LazyVGrid(columns: columns, spacing: rowSpacing) {
                    ForEach(viewModel.rooms) { room in roomLink(for: room) }
                }.id(columns.count)
            }
        }
    }
    @ViewBuilder private func roomLink(for room: LiveRoom) -> some View {
        let pressStyle = LiveCardPressButtonStyle(onPressBegan: { prewarmLiveRoom?(room) })
        if let openLiveRoom {
            Button {
                openLiveRoom(room)
            } label: {
                LiveRoomCard(room: room)
            }.buttonStyle(pressStyle)
                .modifier(LiveRoomCardContextMenu(room: room))
                .accessibilityIdentifier("live.feed.card.\(room.id)")
        } else {
            NavigationLink(value: room) { LiveRoomCard(room: room) }
                .buttonStyle(pressStyle)
                .modifier(LiveRoomCardContextMenu(room: room))
                .accessibilityIdentifier("live.feed.card.\(room.id)")
        }
    }
}

private struct LiveFeedPaginationFooter: View {
    @ObservedObject var viewModel: LiveViewModel
    var body: some View {
        if viewModel.hasMore || viewModel.loadMoreMessage != nil || viewModel.isLoadingMore {
            VStack(spacing: 0) {
                if viewModel.isLoadingMore {
                    LiveFeedFooter(text: "正在加载更多", showsProgress: true)
                } else {
                    if let message = viewModel.loadMoreMessage { LiveFeedFooter(text: message, showsProgress: false) }
                    if viewModel.hasMore {
                        Button(viewModel.loadMoreMessage == nil ? "加载更多" : "继续加载") {
                            Task { await viewModel.loadMore() }
                        }.font(.footnote).frame(minHeight: 44).disabled(viewModel.state.isLoading)
                            .accessibilityIdentifier("live.feed.loadMore")
                    }
                }
            }.frame(maxWidth: .infinity, minHeight: 44).padding(.top, 8).onScrollVisibilityChange(threshold: 0.5) {
                isVisible in
                guard isVisible, viewModel.loadMoreMessage == nil else { return }
                Task { await viewModel.loadMore() }
            }
        }
    }
}

struct LiveFeedSkeletonList: View {
    var columnCount: Int = 2
    var columnSpacing: CGFloat = AdaptiveLayoutPolicy.compactMediaGridColumnSpacing
    var rowSpacing: CGFloat = AdaptiveLayoutPolicy.compactBorderedMediaGridRowSpacing
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: columnSpacing), count: max(columnCount, 1))
    }
    var body: some View {
        SkeletonLoadingContainer {
            LazyVGrid(columns: columns, spacing: rowSpacing) {
                ForEach(0..<max(6, columnCount * 3), id: \.self) { _ in LiveRoomSkeletonCard() }
            }
        }.allowsHitTesting(false)
    }
}

struct LiveFeedFooter: View {
    let text: String
    let showsProgress: Bool
    var body: some View {
        HStack(spacing: 8) {
            if showsProgress { ProgressView().controlSize(.small) }
            Text(text).font(.footnote).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity).padding(.vertical, 10)
    }
}

struct LiveRoomCard: View {
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let room: LiveRoom
    private var title: String { room.title.nilIfEmpty ?? "直播间" }
    private var anchorName: String { room.uname.nilIfEmpty ?? "UP 主" }
    private var areaLabel: String? { room.areaName?.nilIfEmpty ?? room.parentAreaName?.nilIfEmpty }
    private var onlineLabel: String? {
        guard let online = room.online, online > 0 else { return nil }
        return BiliFormatters.compactCount(online)
    }
    private func coverThumbnail(_ raw: String?) -> URL? {
        raw.map { $0.biliCoverThumbnailURL(width: 420, height: 236) }.flatMap(URL.init(string:))
    }
    private var avatarFallbackURL: URL? {
        room.face.flatMap { URL(string: $0.normalizedBiliURL().biliAvatarThumbnailURL(size: 240)) }
    }
    private var accessibilitySummary: String {
        [
            LiveFeedCardPresentationPolicy.liveBadgeTitle, title, anchorName, areaLabel,
            onlineLabel.map { "\($0) 人在线" },
        ].compactMap { $0 }.joined(separator: "，")
    }
    var body: some View {
        let candidates = room.coverCandidates
        VStack(alignment: .leading, spacing: 8) {
            Color.gray.opacity(0.14).aspectRatio(16 / 9, contentMode: .fit).overlay {
                CachedRemoteImage(
                    url: coverThumbnail(candidates.first), fallbackURL: coverThumbnail(candidates.dropFirst().first),
                    targetPixelSize: 420, animatesAppearance: false) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    coverFallbackPlaceholder
                }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            }.overlay(alignment: .topLeading) {
                if LiveFeedCardPresentationPolicy.showsTopLeadingLiveBadge {
                    HStack(spacing: 4.5) {
                        Circle().fill(appTintFillColor).frame(width: 6, height: 6)
                        Text(LiveFeedCardPresentationPolicy.liveBadgeTitle)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                    }.padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.black.opacity(0.54), in: Capsule())
                        .overlay { Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5) }
                        .padding(7)
                        .accessibilityHidden(true)
                }
            }.overlay(alignment: .bottom) {
                if areaLabel != nil || onlineLabel != nil {
                    VideoCoverBottomScrim()
                }
            }.overlay(alignment: .bottom) {
                if areaLabel != nil || onlineLabel != nil {
                    HStack(spacing: 6) {
                        if let areaLabel {
                            Text(areaLabel).font(.caption2.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.black.opacity(0.55), in: Capsule())
                        }
                        Spacer(minLength: 4)
                        if let onlineLabel {
                            HStack(spacing: 3) {
                                Image(systemName: "person.2.fill").font(.system(size: 10, weight: .semibold))
                                Text(onlineLabel).font(.caption2.weight(.semibold)).monospacedDigit()
                            }.foregroundStyle(.white).lineLimit(1).shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                        }
                    }.padding(.horizontal, 7).padding(.bottom, 6)
                }
            }.videoCardBorderedCover(cornerRadius: 16)
            VStack(alignment: .leading, spacing: 5) {
                StableVideoTitleText(title, style: .homeCompact).frame(
                    minHeight: StableVideoTitleText.minimumTwoLineHeight(
                        for: .homeCompact, dynamicTypeSize: dynamicTypeSize), alignment: .topLeading
                ).frame(maxWidth: .infinity, alignment: .leading)
                Text(anchorName).appTypography(.homeCardAuthor, fallback: .caption.weight(.medium))
                    .foregroundStyle(CommentPalette.authorName).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.bottom, 10)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .videoCardBorderedSurface(cornerRadius: 16, showsShadow: false, usesGroupedSurface: true)
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilitySummary)
    }
    @ViewBuilder private var coverFallbackPlaceholder: some View {
        let base = LinearGradient(
            colors: [Color(.secondarySystemFill), Color(.tertiarySystemFill)], startPoint: .topLeading,
            endPoint: .bottomTrailing)
        ZStack {
            base
            if let avatarFallbackURL {
                CachedRemoteImage(url: avatarFallbackURL, targetPixelSize: 180, animatesAppearance: false) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "play.tv").font(.title3).foregroundStyle(.secondary)
                }.frame(width: 48, height: 48).clipShape(Circle()).overlay {
                    Circle().strokeBorder(Color.white.opacity(0.75), lineWidth: 1.5)
                }.shadow(color: .black.opacity(0.18), radius: 6, y: 2)
            } else {
                Image(systemName: "play.tv").font(.title3).foregroundStyle(.secondary)
            }
        }
    }
}
