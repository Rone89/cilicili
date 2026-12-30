import Combine
import SwiftUI
import UIKit

nonisolated enum TopicDetailLayoutPolicy {
    static let minimumInteractiveHeight: CGFloat = 44
    static let collapsedDescriptionLineLimit = 3
    static let descriptionExpansionCharacterThreshold = 68
    static let inlineNavigationTitleScrollThreshold: CGFloat = 68
    static let loadMorePrefetchTailCount = 3

    static func shouldOfferDescriptionExpansion(for text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lineCount = trimmed.components(separatedBy: .newlines).count
        return lineCount > collapsedDescriptionLineLimit || trimmed.count > descriptionExpansionCharacterThreshold
    }

    static func showsInlineNavigationTitle(scrollOffset: CGFloat) -> Bool {
        scrollOffset > inlineNavigationTitleScrollThreshold
    }

    static func cardContentWidth(
        safeWidth: CGFloat,
        horizontalInset: CGFloat,
        maxReadingWidth: CGFloat = AdaptiveLayoutPolicy.readingColumnMaxWidth
    ) -> CGFloat? {
        guard safeWidth.isFinite, safeWidth > 0 else { return nil }
        let boundedWidth = min(safeWidth, maxReadingWidth)
        let resolved = floor(boundedWidth - horizontalInset * 2)
        return resolved > 1 ? resolved : nil
    }
}

nonisolated enum TopicCountFormatter {
    static func compact(_ value: Int64) -> String {
        let clamped = max(0, value)
        if clamped >= 100_000_000 {
            let tenths = Int64((Double(clamped) / 10_000_000.0).rounded(.toNearestOrEven))
            return "\(tenths / 10).\(tenths % 10)亿"
        }
        if clamped >= 10_000 {
            let tenths = Int64((Double(clamped) / 1_000.0).rounded(.toNearestOrEven))
            return "\(tenths / 10).\(tenths % 10)万"
        }
        return String(clamped)
    }

    static func statSummary(viewCount: Int64, discussCount: Int64) -> String {
        "\(compact(viewCount)) 浏览 · \(compact(discussCount)) 讨论"
    }
}

@MainActor final class TopicDetailViewModel: ObservableObject {
    let route: TopicDetailRoute
    @Published private(set) var detail: TopicDetailInfo?
    @Published private(set) var items: [DynamicFeedItem] = []
    @Published private(set) var sortOptions: [TopicSortOption] = []
    @Published private(set) var activeSortBy: Int = 0
    @Published private(set) var isLoadingInitial = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var hasMore = false
    @Published var errorMessage: String?
    @Published var toastMessage: String?
    @Published private(set) var toastNotice: SearchActionFeedbackNotice?
    @Published private(set) var isUpdatingFavorite = false
    @Published private(set) var isUpdatingLike = false

    private let api: BiliAPIClient
    private let sessionStore: SessionStore
    private let contentFilter: DynamicFeedContentFilter
    private var requestGeneration = 0
    private var nextOffset = ""
    private var requestedOffsets: Set<String> = []
    private var hasLoadedOnce = false
    private var hasUserSelectedSort = false
    private var loadMoreTask: Task<Void, Never>?

    init(
        route: TopicDetailRoute,
        api: BiliAPIClient,
        libraryStore: LibraryStore,
        sessionStore: SessionStore
    ) {
        self.route = route
        self.api = api
        self.sessionStore = sessionStore
        self.contentFilter = DynamicFeedContentFilter(libraryStore: libraryStore)
    }

    var resolvedTitle: String {
        let fetched = detail?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return fetched.isEmpty ? route.navigationTitle : fetched
    }

    var inlineNavigationTitle: String {
        "#\(resolvedTitle)"
    }

    func loadInitialIfNeeded() async {
        guard !hasLoadedOnce, !isLoadingInitial else { return }
        hasLoadedOnce = true
        await load(mode: .initial)
    }

    func refresh() async {
        loadMoreTask?.cancel()
        loadMoreTask = nil
        isLoadingMore = false
        await load(mode: items.isEmpty ? .initial : .refresh)
    }

    func selectSort(_ sortBy: Int) async {
        guard sortBy != activeSortBy || (items.isEmpty && errorMessage != nil) else { return }
        hasUserSelectedSort = true
        activeSortBy = sortBy
        requestGeneration += 1
        let generation = requestGeneration
        loadMoreTask?.cancel()
        loadMoreTask = nil
        isLoadingMore = false
        isRefreshing = false
        isLoadingInitial = true
        errorMessage = nil
        nextOffset = ""
        requestedOffsets.removeAll()
        items = []
        hasMore = false

        do {
            let page = try await api.fetchTopicFeed(
                topicID: route.topicID,
                sortBy: sortBy,
                offset: nil,
                pageSize: 20
            )
            guard generation == requestGeneration, !Task.isCancelled else { return }
            applyFeedPage(page, isAppending: false, requestingOffset: "")
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard generation == requestGeneration, !Task.isCancelled else { return }
            errorMessage = Self.userFacingMessage(for: error, fallback: "动态加载失败，请稍后重试")
        }

        if generation == requestGeneration {
            isLoadingInitial = false
        }
    }

    func loadMoreIfNeeded(currentItemID: String) async {
        guard hasMore, !isLoadingInitial, !isRefreshing, !isLoadingMore else { return }
        guard let index = items.firstIndex(where: { $0.id == currentItemID }) else { return }
        let triggerIndex = max(items.count - TopicDetailLayoutPolicy.loadMorePrefetchTailCount, 0)
        guard index >= triggerIndex else { return }
        await loadMore()
    }

    func loadMore() async {
        guard hasMore, !isLoadingInitial, !isRefreshing, !isLoadingMore else { return }
        let cursor = nextOffset.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cursor.isEmpty else {
            hasMore = false
            return
        }
        guard requestedOffsets.insert(cursor).inserted else {
            hasMore = false
            return
        }

        let generation = requestGeneration
        let targetSortBy = activeSortBy
        isLoadingMore = true

        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let page = try await self.api.fetchTopicFeed(
                    topicID: self.route.topicID,
                    sortBy: targetSortBy,
                    offset: cursor,
                    pageSize: 20
                )
                guard generation == self.requestGeneration, !Task.isCancelled else { return }
                self.applyFeedPage(page, isAppending: true, requestingOffset: cursor)
            } catch is CancellationError {
                self.requestedOffsets.remove(cursor)
            } catch {
                guard generation == self.requestGeneration, !Task.isCancelled else { return }
                self.requestedOffsets.remove(cursor)
                self.presentToast(
                    Self.userFacingMessage(for: error, fallback: "加载更多失败，请稍后重试"),
                    isSuccess: false
                )
            }

            if generation == self.requestGeneration {
                self.isLoadingMore = false
                self.loadMoreTask = nil
            }
        }
        loadMoreTask = task
        await task.value
    }

    func toggleFavorite() async {
        guard !isUpdatingFavorite else { return }
        guard sessionStore.isLoggedIn else {
            presentToast("请先登录后操作", isSuccess: false)
            return
        }
        guard let previous = detail else {
            presentToast("话题信息暂未加载，请稍后重试", isSuccess: false)
            return
        }

        let targetState = !previous.isFaved
        var optimistic = previous
        optimistic.isFaved = targetState
        let updatedCount = max(0, previous.favCount + (targetState ? 1 : -1))
        detail = TopicDetailInfo(
            id: optimistic.id,
            name: optimistic.name,
            description: optimistic.description,
            viewCount: optimistic.viewCount,
            discussCount: optimistic.discussCount,
            favCount: updatedCount,
            likeCount: optimistic.likeCount,
            isFaved: targetState,
            isLiked: optimistic.isLiked,
            creator: optimistic.creator
        )
        isUpdatingFavorite = true
        Haptics.light()

        do {
            try await api.setTopicFavorite(topicID: route.topicID, favorited: targetState)
            Haptics.success()
            presentToast(targetState ? "已收藏话题" : "已取消收藏", isSuccess: true)
        } catch {
            detail = previous
            presentToast(Self.userFacingMessage(for: error, fallback: "收藏操作失败，请稍后重试"), isSuccess: false)
        }

        isUpdatingFavorite = false
    }

    func toggleLike() async {
        guard !isUpdatingLike else { return }
        guard sessionStore.isLoggedIn else {
            presentToast("请先登录后操作", isSuccess: false)
            return
        }
        guard let previous = detail else {
            presentToast("话题信息暂未加载，请稍后重试", isSuccess: false)
            return
        }

        let targetState = !previous.isLiked
        let updatedCount = max(0, previous.likeCount + (targetState ? 1 : -1))
        detail = TopicDetailInfo(
            id: previous.id,
            name: previous.name,
            description: previous.description,
            viewCount: previous.viewCount,
            discussCount: previous.discussCount,
            favCount: previous.favCount,
            likeCount: updatedCount,
            isFaved: previous.isFaved,
            isLiked: targetState,
            creator: previous.creator
        )
        isUpdatingLike = true
        Haptics.light()

        do {
            try await api.setTopicLike(
                topicID: route.topicID,
                upMid: previous.creator?.uid ?? 0,
                liked: targetState
            )
            Haptics.success()
            presentToast(targetState ? "已点赞话题" : "已取消点赞", isSuccess: true)
        } catch {
            detail = previous
            presentToast(Self.userFacingMessage(for: error, fallback: "点赞操作失败，请稍后重试"), isSuccess: false)
        }

        isUpdatingLike = false
    }

    func presentToast(_ message: String, isSuccess: Bool) {
        toastMessage = message
        toastNotice = SearchActionFeedbackNotice(isSuccess: isSuccess, message: message)
    }

    func setToastNotice(_ notice: SearchActionFeedbackNotice?) {
        toastNotice = notice
        if notice == nil {
            toastMessage = nil
        }
    }

    private enum LoadMode {
        case initial
        case refresh
    }

    private func load(mode: LoadMode) async {
        requestGeneration += 1
        let generation = requestGeneration
        let targetSortBy = activeSortBy

        switch mode {
        case .initial:
            isLoadingInitial = true
            errorMessage = nil
        case .refresh:
            isRefreshing = true
        }

        async let detailResult: Result<TopicDetailInfo, Error> = {
            do {
                return .success(try await api.fetchTopicDetail(topicID: route.topicID))
            } catch {
                return .failure(error)
            }
        }()

        async let feedResult: Result<TopicFeedPage, Error> = {
            do {
                return .success(
                    try await api.fetchTopicFeed(
                        topicID: route.topicID,
                        sortBy: targetSortBy,
                        offset: nil,
                        pageSize: 20
                    )
                )
            } catch {
                return .failure(error)
            }
        }()

        let resolvedDetail = await detailResult
        let resolvedFeed = await feedResult

        guard generation == requestGeneration, !Task.isCancelled else { return }

        if case .success(let info) = resolvedDetail {
            detail = info
        }

        switch resolvedFeed {
        case .success(let page):
            requestedOffsets.removeAll()
            applyFeedPage(page, isAppending: false, requestingOffset: "")
            errorMessage = nil
        case .failure(let error):
            if !(error is CancellationError) {
                let message = Self.userFacingMessage(for: error, fallback: "话题动态加载失败，请稍后重试")
                if items.isEmpty {
                    errorMessage = message
                } else {
                    presentToast(message, isSuccess: false)
                }
            }
        }

        if generation == requestGeneration {
            isLoadingInitial = false
            isRefreshing = false
        }
    }

    private func applyFeedPage(_ page: TopicFeedPage, isAppending: Bool, requestingOffset: String) {
        let displayable = contentFilter.displayable(page.items)
        let filtered = contentFilter.filtered(displayable)

        if isAppending {
            items = contentFilter.uniqueAppendItems(filtered, to: items)
        } else {
            items = contentFilter.uniqueAppendItems(filtered, to: [])
        }

        if !page.sortOptions.isEmpty {
            sortOptions = page.sortOptions
            if !hasUserSelectedSort, let serverActive = page.activeSortBy,
                page.sortOptions.contains(where: { $0.sortBy == serverActive })
            {
                activeSortBy = serverActive
            }
        }

        let returnedOffset = page.offset.trimmingCharacters(in: .whitespacesAndNewlines)
        let repeatsCursor =
            !returnedOffset.isEmpty
            && (returnedOffset == requestingOffset || requestedOffsets.contains(returnedOffset))

        if !page.hasMore || returnedOffset.isEmpty || repeatsCursor {
            nextOffset = ""
            hasMore = false
        } else {
            nextOffset = returnedOffset
            hasMore = true
        }
    }

    private static func userFacingMessage(for error: Error, fallback: String) -> String {
        if let apiError = error as? BiliAPIError {
            switch apiError {
            case .missingSESSDATA, .missingCSRF:
                return "请先登录后操作"
            case .api(let code, let message):
                if code == -101 { return "请先登录后操作" }
                let trimmed = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return trimmed.isEmpty ? fallback : trimmed
            default:
                return apiError.localizedDescription
            }
        }
        let message = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return message.isEmpty ? fallback : message
    }
}

@MainActor private final class TopicDetailViewModelHolder: ObservableObject {
    @Published private(set) var viewModel: TopicDetailViewModel?
    private var configuredTopicID: Int64?

    func configure(
        route: TopicDetailRoute,
        api: BiliAPIClient,
        libraryStore: LibraryStore,
        sessionStore: SessionStore
    ) {
        guard configuredTopicID != route.topicID || viewModel == nil else { return }
        configuredTopicID = route.topicID
        viewModel = TopicDetailViewModel(
            route: route,
            api: api,
            libraryStore: libraryStore,
            sessionStore: sessionStore
        )
    }
}

struct TopicDetailDestinationView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @EnvironmentObject private var sessionStore: SessionStore
    let route: TopicDetailRoute
    @StateObject private var holder = TopicDetailViewModelHolder()

    var body: some View {
        Group {
            if let viewModel = holder.viewModel {
                TopicDetailContentView(viewModel: viewModel)
            } else {
                InitialContentLoadingView(title: "正在加载话题")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemBackground))
                    .navigationTitle(route.navigationTitle)
                    .navigationHistoryTitle(route.navigationTitle)
            }
        }
        .environment(\.isRootTabContent, false)
        .contentStateCanvasStyle(.standard)
        .navigationBarTitleDisplayMode(.inline)
        .bottomBarBackButton()
        .task(id: route.topicID) {
            holder.configure(
                route: route,
                api: dependencies.api,
                libraryStore: dependencies.libraryStore,
                sessionStore: sessionStore
            )
            if let viewModel = holder.viewModel {
                await viewModel.loadInitialIfNeeded()
            }
        }
    }
}

private struct TopicDetailContentView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @ObservedObject var viewModel: TopicDetailViewModel

    @State private var showsInlineTitle = false
    @State private var isDescriptionExpanded = false
    @State private var browserItem: InAppBrowserItem?
    @State private var viewportSize: CGSize = .zero
    @State private var trailingChromeClearance: CGFloat = 0

    private var horizontalInset: CGFloat {
        guard viewportSize.width > 0 else { return LibraryStore.standardPageHorizontalInset }
        return AdaptiveLayoutPolicy.horizontalInset(
            for: viewportSize.width,
            horizontalSizeClass: horizontalSizeClass,
            containerHeight: viewportSize.height > 0 ? viewportSize.height : 900,
            adaptiveEnabled: true
        )
    }

    private var cardContentWidth: CGFloat? {
        TopicDetailLayoutPolicy.cardContentWidth(
            safeWidth: viewportSize.width,
            horizontalInset: horizontalInset
        )
    }

    private var toastNoticeBinding: Binding<SearchActionFeedbackNotice?> {
        Binding(
            get: { viewModel.toastNotice },
            set: { newValue in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    viewModel.setToastNotice(newValue)
                }
            }
        )
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                TopicHeroHeaderView(
                    route: viewModel.route,
                    detail: viewModel.detail,
                    isDescriptionExpanded: $isDescriptionExpanded,
                    isUpdatingLike: viewModel.isUpdatingLike,
                    isUpdatingFavorite: viewModel.isUpdatingFavorite,
                    onToggleLike: { Task { await viewModel.toggleLike() } },
                    onToggleFavorite: { Task { await viewModel.toggleFavorite() } },
                    onCopyDescription: { text in
                        UIPasteboard.general.string = text
                        Haptics.success()
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.26)) {
                            viewModel.presentToast("已复制话题简介", isSuccess: true)
                        }
                    }
                )
                .padding(.horizontal, horizontalInset)
                .padding(.top, 12)
                .padding(.bottom, viewModel.sortOptions.count > 1 ? 12 : 16)
                .adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.readingColumnMaxWidth)

                if viewModel.sortOptions.count > 1 {
                    TopicSortOptionStrip(
                        options: viewModel.sortOptions,
                        activeSortBy: viewModel.activeSortBy,
                        horizontalInset: horizontalInset,
                        isLoading: viewModel.isLoadingInitial,
                        onSelect: { sortBy in
                            Haptics.light()
                            Task { await viewModel.selectSort(sortBy) }
                        }
                    )
                    .padding(.bottom, 10)
                    .adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.readingColumnMaxWidth)
                }

                Divider()
                    .padding(.horizontal, horizontalInset)
                    .adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.readingColumnMaxWidth)

                feedSection
                    .adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.readingColumnMaxWidth)
            }
            .padding(.trailing, trailingChromeClearance)
            .padding(.bottom, 28)
        }
        .background(Color(.systemBackground))
        .contentStateCanvasStyle(.standard)
        .defersRemoteImageLoadsDuringFastScroll()
        .nativeTopNavigationChrome()
        .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)
        .navigationTitle(showsInlineTitle ? viewModel.inlineNavigationTitle : "")
        .navigationBarTitleDisplayMode(.inline)
        .navigationHistoryTitle(viewModel.resolvedTitle)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            let offset = geometry.contentOffset.y + geometry.contentInsets.top
            return TopicDetailLayoutPolicy.showsInlineNavigationTitle(scrollOffset: offset)
        } action: { _, shouldShow in
            if shouldShow != showsInlineTitle {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    showsInlineTitle = shouldShow
                }
            }
        }
        .onAdaptiveViewportChange(.content) { geometry in
            let rounded = CGSize(width: geometry.safeSize.width, height: geometry.safeSize.height.rounded(.down))
            if abs(rounded.width - viewportSize.width) > 0.5 || abs(rounded.height - viewportSize.height) > 0.5 {
                viewportSize = rounded
            }
            if abs(trailingChromeClearance - geometry.trailingChromeClearance) > 0.5 {
                trailingChromeClearance = geometry.trailingChromeClearance
            }
        }
        .refreshable {
            await viewModel.refresh()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                moreActionsMenu
            }
        }
        .sheet(item: $browserItem) { item in
            InAppBrowserView(url: item.url)
                .ignoresSafeArea()
        }
        .floatingGlassNoticeOverlay(
            notice: toastNoticeBinding,
            minimumHeight: TopicDetailLayoutPolicy.minimumInteractiveHeight
        )
    }

    @ViewBuilder private var feedSection: some View {
        let items = viewModel.items
        if items.isEmpty && viewModel.isLoadingInitial {
            DynamicFeedSkeletonList()
                .padding(.horizontal, horizontalInset)
                .accessibilityLabel("正在加载话题动态")
        } else if items.isEmpty, let errorMessage = viewModel.errorMessage {
            ErrorStateView(
                title: "话题动态加载失败",
                message: errorMessage,
                horizontalMargin: horizontalInset
            ) {
                Task { await viewModel.refresh() }
            }
            .padding(.top, 48)
        } else if items.isEmpty {
            EmptyStateView(
                title: "暂无动态",
                systemImage: "number",
                message: "这个话题下暂时没有可展示的内容，下拉刷新试试。",
                horizontalMargin: horizontalInset
            )
            .padding(.top, 48)
        } else {
            let lastItemID = items.last?.id
            let triggerIndex = max(items.count - TopicDetailLayoutPolicy.loadMorePrefetchTailCount, 0)
            let triggerItemID = items.indices.contains(triggerIndex) ? items[triggerIndex].id : lastItemID

            LazyVStack(spacing: 0) {
                ForEach(items) { item in
                    VStack(spacing: 0) {
                        DynamicFeedCard(
                            item: item,
                            api: dependencies.api,
                            contentWidth: cardContentWidth
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .dynamicLoadMoreTask(
                            if: item.id == triggerItemID || item.id == lastItemID,
                            id: "\(viewModel.activeSortBy)-\(item.id)"
                        ) {
                            await viewModel.loadMoreIfNeeded(currentItemID: item.id)
                        }

                        if item.id != lastItemID {
                            Divider().padding(.leading, 66)
                        }
                    }
                }

                feedFooter
                    .padding(.top, 8)
            }
            .padding(.horizontal, horizontalInset)
        }
    }

    @ViewBuilder private var feedFooter: some View {
        if viewModel.isLoadingMore {
            InlineLoadingStateView(title: "正在加载更多")
                .padding(.vertical, 8)
        } else if viewModel.hasMore {
            Button {
                Haptics.light()
                Task { await viewModel.loadMore() }
            } label: {
                Label("加载更多", systemImage: "chevron.down")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: TopicDetailLayoutPolicy.minimumInteractiveHeight)
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .padding(.vertical, 10)
        } else {
            Text("已加载全部内容")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
        }
    }

    private var moreActionsMenu: some View {
        Menu {
            ShareLink(
                item: viewModel.route.canonicalWebURL,
                subject: Text("#\(viewModel.resolvedTitle)")
            ) {
                Label("分享话题", systemImage: "square.and.arrow.up")
            }

            Button {
                Haptics.light()
                browserItem = InAppBrowserItem(url: viewModel.route.canonicalWebURL)
            } label: {
                Label("在浏览器中打开", systemImage: "safari")
            }

            Button {
                UIPasteboard.general.string = viewModel.route.canonicalWebURL.absoluteString
                Haptics.success()
                withAnimation(reduceMotion ? nil : .spring(duration: 0.26)) {
                    viewModel.presentToast("已复制话题链接", isSuccess: true)
                }
            } label: {
                Label("复制话题链接", systemImage: "doc.on.doc")
            }

            Divider()

            Button {
                Haptics.light()
                Task { await viewModel.refresh() }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
        } label: {
            Label("更多操作", systemImage: "ellipsis")
                .labelStyle(.iconOnly)
                .tint(.primary)
                .foregroundStyle(.primary)
        }
        .accessibilityLabel("更多操作")
        .accessibilityIdentifier("topic.detail.moreMenu")
    }
}

private struct TopicHeroHeaderView: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let route: TopicDetailRoute
    let detail: TopicDetailInfo?
    @Binding var isDescriptionExpanded: Bool
    let isUpdatingLike: Bool
    let isUpdatingFavorite: Bool
    let onToggleLike: () -> Void
    let onToggleFavorite: () -> Void
    let onCopyDescription: (String) -> Void

    private var resolvedTitle: String {
        let fetched = detail?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return fetched.isEmpty ? route.navigationTitle : fetched
    }

    private var trimmedDescription: String {
        detail?.description.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "number")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(appTintColor)
                    .frame(width: 30, height: 30)
                    .background(appTintColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .padding(.top, 1)
                    .accessibilityHidden(true)

                Text(resolvedTitle)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("topic.detail.title")
            }

            if !trimmedDescription.isEmpty {
                descriptionBlock(trimmedDescription)
            }

            if let detail {
                statsAndCreatorRow(detail)
                actionButtonsRow(detail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func descriptionBlock(_ text: String) -> some View {
        let offersExpansion = TopicDetailLayoutPolicy.shouldOfferDescriptionExpansion(for: text)
        return VStack(alignment: .leading, spacing: 4) {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(isDescriptionExpanded ? nil : TopicDetailLayoutPolicy.collapsedDescriptionLineLimit)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard offersExpansion else { return }
                    Haptics.light()
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                        isDescriptionExpanded.toggle()
                    }
                }
                .contextMenu {
                    Button {
                        onCopyDescription(text)
                    } label: {
                        Label("复制简介", systemImage: "doc.on.doc")
                    }
                    if offersExpansion {
                        Button {
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                                isDescriptionExpanded.toggle()
                            }
                        } label: {
                            Label(
                                isDescriptionExpanded ? "收起简介" : "展开全文",
                                systemImage: isDescriptionExpanded ? "chevron.up" : "chevron.down"
                            )
                        }
                    }
                }

            if offersExpansion {
                Button {
                    Haptics.light()
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                        isDescriptionExpanded.toggle()
                    }
                } label: {
                    Text(isDescriptionExpanded ? "收起" : "展开")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(appTintColor)
                        .padding(.vertical, 2)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func statsAndCreatorRow(_ detail: TopicDetailInfo) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                statsText(detail)
                if let creator = detail.creator, creator.uid > 0 {
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                    creatorLink(creator)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                statsText(detail)
                if let creator = detail.creator, creator.uid > 0 {
                    creatorLink(creator)
                }
            }
        }
    }

    private func statsText(_ detail: TopicDetailInfo) -> some View {
        Text(
            TopicCountFormatter.statSummary(
                viewCount: detail.viewCount,
                discussCount: detail.discussCount
            )
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .lineLimit(1)
    }

    private func creatorLink(_ creator: TopicCreator) -> some View {
        let owner = VideoOwner(mid: Int(creator.uid), name: creator.name, face: creator.face)
        return VideoOwnerRouteLink(owner: owner) {
            HStack(spacing: 5) {
                if let face = creator.face?.normalizedBiliURL(),
                    let avatarURL = URL(string: face.biliImageThumbnailURL(maxSide: 96))
                {
                    CachedRemoteImage(url: avatarURL, targetPixelSize: 96) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Circle().fill(Color(.tertiarySystemFill))
                    }
                    .frame(width: 18, height: 18)
                    .clipShape(Circle())
                } else {
                    Image(systemName: "person.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }

                Text(creator.name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text("发起")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel("\(creator.name) 发起，查看 UP 主主页")
    }

    private func actionButtonsRow(_ detail: TopicDetailInfo) -> some View {
        HStack(spacing: 10) {
            TopicActionCapsuleButton(
                title: detail.likeCount > 0 ? TopicCountFormatter.compact(detail.likeCount) : "点赞",
                systemImage: detail.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                isSelected: detail.isLiked,
                isBusy: isUpdatingLike,
                accessibilityLabel: detail.isLiked ? "取消点赞话题" : "点赞话题",
                accessibilityIdentifier: "topic.detail.likeButton",
                action: onToggleLike
            )

            TopicActionCapsuleButton(
                title: detail.favCount > 0 ? TopicCountFormatter.compact(detail.favCount) : "收藏",
                systemImage: detail.isFaved ? "star.fill" : "star",
                isSelected: detail.isFaved,
                isBusy: isUpdatingFavorite,
                accessibilityLabel: detail.isFaved ? "取消收藏话题" : "收藏话题",
                accessibilityIdentifier: "topic.detail.favoriteButton",
                action: onToggleFavorite
            )

            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }
}

private struct TopicActionCapsuleButton: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor

    let title: String
    let systemImage: String
    let isSelected: Bool
    let isBusy: Bool
    let accessibilityLabel: String
    let accessibilityIdentifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.footnote.weight(.semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.footnote.weight(isSelected ? .semibold : .medium))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? softBadgeTextColor : .secondary)
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(
                isSelected ? appTintColor.opacity(0.14) : Color(.tertiarySystemFill),
                in: Capsule()
            )
            .overlay {
                if isSelected {
                    Capsule()
                        .strokeBorder(appTintColor.opacity(0.30), lineWidth: 0.75)
                }
            }
            .frame(minHeight: TopicDetailLayoutPolicy.minimumInteractiveHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .opacity(isBusy ? 0.72 : 1.0)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

private struct TopicSortOptionStrip: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let options: [TopicSortOption]
    let activeSortBy: Int
    let horizontalInset: CGFloat
    let isLoading: Bool
    let onSelect: (Int) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(options) { option in
                        let isSelected = option.sortBy == activeSortBy
                        Button {
                            onSelect(option.sortBy)
                        } label: {
                            Text(option.sortName)
                                .font(.footnote.weight(isSelected ? .semibold : .medium))
                                .lineLimit(1)
                                .foregroundStyle(isSelected ? softBadgeTextColor : .primary)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 32)
                                .background(
                                    isSelected ? appTintColor.opacity(0.14) : Color(.tertiarySystemFill),
                                    in: Capsule()
                                )
                                .overlay {
                                    if isSelected {
                                        Capsule()
                                            .strokeBorder(appTintColor.opacity(0.30), lineWidth: 0.75)
                                    }
                                }
                                .frame(minHeight: TopicDetailLayoutPolicy.minimumInteractiveHeight)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isLoading && isSelected)
                        .id(option.id)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityIdentifier("topic.detail.sort.\(option.sortBy)")
                    }
                }
                .padding(.horizontal, horizontalInset)
            }
            .onChange(of: activeSortBy) { _, targetID in
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                    proxy.scrollTo(targetID, anchor: .center)
                }
            }
        }
    }
}
