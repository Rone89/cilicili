import SwiftUI

nonisolated private struct SearchListViewportGeometry: Equatable, Sendable {
    let safeSize: CGSize
    let trailingChromeClearance: CGFloat
}

struct SearchListView: View {
    @Environment(\.rootTabScrollRequest) private var rootTabScrollRequest
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject var viewModel: SearchViewModel
    let showsHotSearches: Bool
    var titleState: FeedChromeTitleState? = nil
    @State private var scrollPosition = ScrollPosition()
    @State private var isPaginationVisible = false
    @State private var containerSize: CGSize = .zero
    @State private var trailingChromeClearance: CGFloat = 0
    // Offset samples do not drive UI updates while the user scrolls.
    @State private var scrollOffsets = ScrollOffsets()

    private final class ScrollOffsets {
        var current: CGFloat = 0
        var saved: CGFloat?
    }

    private var horizontalInset: CGFloat {
        containerSize.width > 0
            ? AdaptiveLayoutPolicy.horizontalInset(
                for: containerSize.width,
                horizontalSizeClass: horizontalSizeClass,
                containerHeight: containerSize.height,
                adaptiveEnabled: true
            )
            : LibraryStore.standardPageHorizontalInset
    }

    private var discoveryColumnCount: Int {
        containerSize.width > 0
            ? AdaptiveLayoutPolicy.searchDiscoveryColumnCount(
                containerWidth: containerSize.width,
                containerHeight: containerSize.height,
                horizontalSizeClass: horizontalSizeClass,
                adaptiveEnabled: true
            )
            : 2
    }

    private var resultColumnCount: Int {
        containerSize.width > 0
            ? AdaptiveLayoutPolicy.listCardColumnCount(
                containerWidth: containerSize.width,
                containerHeight: containerSize.height,
                horizontalSizeClass: horizontalSizeClass,
                adaptiveEnabled: true
            )
            : 1
    }

    private var discoveryColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10), count: max(discoveryColumnCount, 1))
    }

    private var resultColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: max(resultColumnCount, 1))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if !viewModel.showsDiscovery {
                    SearchScopeBar(viewModel: viewModel, horizontalInset: horizontalInset)
                        .padding(.horizontal, -horizontalInset)
                }
                if viewModel.showsDiscovery {
                    discoveryContent
                } else if viewModel.results.isEmpty && viewModel.state.isLoading {
                    SearchLoadingContent(scope: viewModel.selectedScope, columnCount: resultColumnCount)
                } else if viewModel.showsEmptyResults {
                    emptyResultsView
                } else {
                    resultsContent
                }
            }
            .adaptiveCenteredFeedContainer(
                maxWidth: AdaptiveLayoutPolicy.searchResultsMaxWidth,
                horizontalInset: horizontalInset,
                trailingChromeClearance: trailingChromeClearance
            )
            .padding(.bottom, 18)
        }
        .onGeometryChange(for: SearchListViewportGeometry.self) { geometry in
            SearchListViewportGeometry(
                safeSize: AdaptiveLayoutPolicy.safeContentSize(for: geometry),
                trailingChromeClearance: AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: geometry)
            )
        } action: { _, geometry in
            let rounded = CGSize(width: geometry.safeSize.width, height: geometry.safeSize.height.rounded(.down))
            if abs(rounded.width - containerSize.width) > 0.5
                || abs(rounded.height - containerSize.height) > 0.5 {
                containerSize = rounded
            }
            if abs(trailingChromeClearance - geometry.trailingChromeClearance) > 0.5 {
                trailingChromeClearance = geometry.trailingChromeClearance
            }
        }
        .accessibilityIdentifier("search.results")
        .scrollPosition($scrollPosition)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { _, offset in
            scrollOffsets.current = offset
        }
        .onScrollGeometryChange(for: SearchTitleScrollSample.self) { geometry in
            SearchTitleScrollSample(
                sum: geometry.contentOffset.y + geometry.contentInsets.top,
                insetsTop: geometry.contentInsets.top
            )
        } action: { _, sample in
            titleState?.update(scrollSum: sample.sum, insetsTop: sample.insetsTop)
        }
        .onDisappear { scrollOffsets.saved = scrollOffsets.current }
        .onAppear {
            if let saved = scrollOffsets.saved {
                scrollPosition.scrollTo(y: saved)
            }
        }
        .onChange(of: rootTabScrollRequest) { _, request in
            guard request != nil, scrollOffsets.current > 0.5 else { return }
            scrollOffsets.saved = nil
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.34)) {
                scrollPosition.scrollTo(edge: .top)
            }
        }
        .onChange(of: viewModel.query) { _, _ in resetScrollPosition() }
        .onChange(of: viewModel.selectedScope) { _, _ in resetScrollPosition() }
        .onChange(of: viewModel.selectedOrder) { _, _ in resetScrollPosition() }
        .contentMargins(.top, 0, for: .scrollContent)
        .scrollDismissesKeyboard(.immediately)
        .scrollBounceBehavior(.always, axes: .vertical)
        .defersRemoteImageLoadsDuringFastScroll()
        .background(Color(.systemGroupedBackground))
        .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)
    }

    private func resetScrollPosition() {
        scrollOffsets.saved = nil
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            scrollPosition.scrollTo(edge: .top)
        }
    }

    @ViewBuilder
    private var discoveryContent: some View {
        if viewModel.showsSuggestions {
            SearchContentSection(title: "搜索建议", systemImage: "sparkle.magnifyingglass") {
                VStack(spacing: 0) {
                    ForEach(viewModel.suggestions.prefix(8)) { item in
                        SearchSuggestionRow(item: item) {
                            Task { await viewModel.searchSuggestion(item) }
                        }
                    }
                }
            }
        } else {
            if !viewModel.searchHistory.isEmpty {
                searchHistorySection
            }

            if !showsHotSearches {
                if viewModel.searchHistory.isEmpty {
                    SearchDiscoveryEmptyCard(title: "开始搜索", message: "输入关键词后搜索内容。")
                }
            } else if viewModel.hotSearchState.isLoading {
                SearchDiscoveryLoadingCard(columnCount: discoveryColumnCount)
            } else if viewModel.hotSearches.isEmpty {
                if viewModel.searchHistory.isEmpty {
                    SearchDiscoveryEmptyCard(title: "暂无热门搜索", message: "输入关键词后搜索。")
                }
            } else {
                SearchContentSection(title: "大家都在搜", systemImage: "flame.fill") {
                    LazyVGrid(columns: discoveryColumns, alignment: .leading, spacing: 10) {
                        ForEach(displayedHotSearches) { item in
                            SearchDiscoveryChip(item: item) {
                                Task { await viewModel.searchHotSearch(item) }
                            }
                        }
                    }
                }
            }
        }
    }

    private var searchHistorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("搜索历史", systemImage: "clock.arrow.circlepath")
                    .font(.headline)
                    .labelStyle(.titleAndIcon)

                Spacer()

                Button("清空") {
                    viewModel.clearSearchHistory()
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("search.history.clear")
            }

            PlaybackSettingsWrappingFlowLayout(spacing: 8, rowSpacing: 8) {
                ForEach(Array(viewModel.searchHistory.enumerated()), id: \.element) { index, keyword in
                    Button {
                        Task { await viewModel.searchHistoryItem(keyword) }
                    } label: {
                        Text(keyword)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                            .overlay {
                                Capsule()
                                    .stroke(Color(.separator).opacity(0.10), lineWidth: 0.6)
                            }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("删除此条记录", systemImage: "trash", role: .destructive) {
                            viewModel.removeSearchHistoryItem(keyword)
                        }
                    }
                    .accessibilityLabel("搜索历史，\(keyword)")
                    .accessibilityIdentifier("search.history.item.\(index)")
                }
            }
        }
    }

    @ViewBuilder
    private var resultsContent: some View {
        if resultColumnCount > 1 {
            LazyVGrid(columns: resultColumns, alignment: .leading, spacing: 12) {
                ForEach(viewModel.results) { result in
                    SearchStructuredResultCard(result: result)
                        .equatable()
                }
            }
        } else {
            ForEach(viewModel.results) { result in
                SearchStructuredResultCard(result: result)
                    .equatable()
            }
        }

        if !viewModel.results.isEmpty {
            Color.clear
                .frame(height: 1)
                .accessibilityHidden(true)
                .onAppear {
                    isPaginationVisible = true
                    requestNextPage()
                }
                .onDisappear { isPaginationVisible = false }
                .onChange(of: viewModel.state.isLoading) { _, isLoading in
                    if !isLoading { requestNextPage() }
                }
        }

        if viewModel.state.isLoading {
            SearchLoadingContent(
                scope: viewModel.selectedScope,
                count: max(4, resultColumnCount * 2),
                showsTitle: false,
                columnCount: resultColumnCount
            )
        }
    }

    private func requestNextPage() {
        guard isPaginationVisible, viewModel.state == .loaded else { return }
        Task {
            await viewModel.loadMoreIfNeeded(current: viewModel.results.last)
        }
    }

    private var displayedHotSearches: [HotSearchItem] {
        Array(viewModel.hotSearches.prefix(10))
    }

    private var emptyResultsView: some View {
        EmptyStateView(
            title: viewModel.emptyResultsTitle,
            systemImage: viewModel.selectedScope.systemImage,
            message: "换个关键词或切换搜索类型试试。"
        )
        .padding(.top, 10)
    }

}

private struct SearchSuggestionRow: View {
    let item: SearchSuggestItem
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                Text(item.value)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.left")
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("搜索建议：\(item.value)")
    }
}

private struct SearchContentSection<Content: View>: View {
    let title: String
    let systemImage: String
    let content: Content

    init(title: String, systemImage: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .labelStyle(.titleAndIcon)
                .foregroundStyle(.primary)

            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SearchDiscoveryChip: View {
    let item: HotSearchItem
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(item.showName ?? item.keyword)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color(.separator).opacity(0.10), lineWidth: 0.6)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("热门搜索，\(item.showName ?? item.keyword)")
    }
}

private struct SearchDiscoveryLoadingCard: View {
    var columnCount: Int = 2

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10), count: max(columnCount, 1))
    }

    var body: some View {
        SearchContentSection(title: "大家都在搜", systemImage: "flame.fill") {
            SkeletonLoadingContainer {
                LazyVGrid(
                    columns: columns,
                    spacing: 10
                ) {
                    ForEach(0..<10, id: \.self) { _ in
                        SkeletonBlock(height: 44, shape: .rounded(14))
                    }
                }
            }
        }
        .accessibilityLabel("正在加载热门搜索")
    }
}

private struct SearchDiscoveryEmptyCard: View {
    let title: String
    let message: String

    var body: some View {
        EmptyStateView(title: title, systemImage: "magnifyingglass", message: message)
            .padding(.top, 10)
    }
}

private struct SearchStructuredResultCard: View, Equatable {
    let result: SearchResultItem

    var body: some View {
        Group {
            switch result {
            case .video(let video):
                VideoRouteLink(video) {
                    SearchVideoResultRow(video: video)
                }
            default:
                SearchResultRouteRow(result: result)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .compactVideoResultSurface(cornerRadius: 18)
                    .buttonStyle(.plain)
            }
        }
    }
}

struct SearchLoadingContent: View {
    var scope: SearchScope = .video
    var count = 8
    var showsTitle = true
    var columnCount = 1

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: max(columnCount, 1))
    }

    var body: some View {
        SkeletonLoadingContainer {
            VStack(alignment: .leading, spacing: showsTitle ? 16 : 12) {
                if showsTitle {
                    Label("正在搜索", systemImage: "magnifyingglass")
                        .font(.headline)
                        .labelStyle(.titleAndIcon)
                }

                if columnCount > 1 {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(0..<count, id: \.self) { _ in
                            SearchScopedResultSkeletonRow(scope: scope)
                        }
                    }
                } else {
                    ForEach(0..<count, id: \.self) { _ in
                        SearchScopedResultSkeletonRow(scope: scope)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .allowsHitTesting(false)
    }
}

private struct SearchScopedResultSkeletonRow: View {
    let scope: SearchScope

    var body: some View {
        switch scope {
        case .user:
            SearchNonVideoResultSkeletonRow(style: .user)
        case .bangumi, .movie:
            SearchNonVideoResultSkeletonRow(style: .media)
        case .article:
            SearchNonVideoResultSkeletonRow(style: .article)
        case .video, .live:
            SearchVideoResultSkeletonRow()
        }
    }
}

private struct SearchNonVideoResultSkeletonRow: View {
    enum Style {
        case user
        case media
        case article
    }

    let style: Style
    private let cornerRadius: CGFloat = 18

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            leadingBlock
            textColumn
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .compactVideoResultSurface(cornerRadius: cornerRadius)
        .allowsHitTesting(false)
        .accessibilityLabel("正在加载搜索结果")
    }

    @ViewBuilder
    private var leadingBlock: some View {
        switch style {
        case .user:
            SkeletonBlock(width: 54, height: 54, shape: .circle)
        case .media:
            SkeletonBlock(width: 76, height: 102, shape: .rounded(10))
        case .article:
            SkeletonBlock(width: 78, height: 78, shape: .rounded(8))
        }
    }

    private var textColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            SkeletonBlock(width: 132, height: 15, shape: .rounded(5))

            switch style {
            case .user:
                SkeletonBlock(width: 188, height: 12, shape: .capsule)
                Spacer(minLength: 0)
                HStack(spacing: 12) {
                    SkeletonBlock(width: 62, height: 11, shape: .capsule)
                    SkeletonBlock(width: 72, height: 11, shape: .capsule)
                }
            case .media:
                SkeletonBlock(width: 92, height: 18, shape: .capsule)
                SkeletonBlock(width: 150, height: 11, shape: .capsule)
                SkeletonBlock(height: 12, shape: .rounded(5))
                SkeletonBlock(width: 180, height: 12, shape: .rounded(5))
            case .article:
                SkeletonBlock(width: 168, height: 15, shape: .rounded(5))
                SkeletonBlock(width: 112, height: 11, shape: .capsule)
                SkeletonBlock(height: 11, shape: .rounded(5))
            }
        }
        .frame(
            maxWidth: .infinity,
            minHeight: minimumHeight,
            alignment: .topLeading
        )
    }

    private var minimumHeight: CGFloat {
        switch style {
        case .user:
            return 58
        case .media:
            return 102
        case .article:
            return 78
        }
    }

}

/// Horizontally scrollable category row; the first capsule rests 20pt from the screen edge.
private struct SearchScopeBar: View {
    @ObservedObject var viewModel: SearchViewModel
    var horizontalInset: CGFloat = 20

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SearchScope.allCases) { scope in
                    let selected = scope == viewModel.selectedScope
                    Button {
                        Task { await viewModel.selectScope(scope) }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: scope.systemImage)
                            if selected {
                                Text(scope.title)
                                    .lineLimit(1)
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, selected ? 16 : 0)
                        .frame(minWidth: 44, minHeight: 44)
                        .foregroundStyle(selected ? Color(.systemBackground) : Color.primary)
                        .background(selected ? Color.primary : Color(.secondarySystemGroupedBackground), in: Capsule())
                        .animation(.smooth(duration: 0.25), value: selected)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("搜索类型：\(scope.title)")
                    .accessibilityValue(selected ? "已选中" : "未选中")
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                    .accessibilityIdentifier("search.scope.\(scope.rawValue)")
                }
            }
            .padding(.horizontal, horizontalInset)
        }
            .padding(.vertical, 8)
            .background(Color(.systemGroupedBackground))
    }
}

private struct SearchTitleScrollSample: Equatable {
    let sum: CGFloat
    let insetsTop: CGFloat
}
