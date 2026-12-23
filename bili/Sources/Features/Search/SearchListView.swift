import SwiftUI
import UIKit

nonisolated private struct SearchListViewportGeometry: Equatable, Sendable {
    let safeSize: CGSize
    let trailingChromeClearance: CGFloat
}

private struct SearchTitleScrollSample: Equatable { let sum, insetsTop: CGFloat }

nonisolated struct SearchActionFeedbackNotice: Equatable {
    let id: UUID
    let isSuccess: Bool
    let message: String
    init(isSuccess: Bool, message: String) {
        self.id = UUID()
        self.isSuccess = isSuccess
        self.message = message
    }
}

nonisolated enum SearchPresentationPolicy {
    static let minimumChipHeight: CGFloat = 44
    static let showsVideoCoverDurationBadge = true
    static let showsHotSearchRankNumbers = true

    static func effectiveColumnCount(baseColumnCount: Int, isAccessibilitySize: Bool) -> Int {
        isAccessibilitySize ? 1 : max(1, baseColumnCount)
    }
    static func liveRoomDisplayTitle(_ rawTitle: String) -> String {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未知直播间" : trimmed
    }
    static func liveRoomDisplayAnchor(_ rawAnchor: String) -> String {
        let trimmed = rawAnchor.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未知主播" : trimmed
    }
    static func isTopHotSearchRank(_ oneBasedRank: Int) -> Bool {
        oneBasedRank >= 1 && oneBasedRank <= 3
    }
}

private struct SearchCardPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.975 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

struct SearchListView: View {
    @Environment(\.rootTabScrollRequest) private var rootTabScrollRequest
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.padGridColumnDensity) private var padGridColumnDensity
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @ObservedObject var viewModel: SearchViewModel
    let showsHotSearches: Bool
    var titleState: FeedChromeTitleState? = nil
    var onDismissKeyboard: (() -> Void)? = nil
    var onFocusSearch: (() -> Void)? = nil
    @State private var scrollPosition = ScrollPosition()
    @State private var isPaginationVisible = false
    @State private var containerSize: CGSize = .zero
    @State private var trailingChromeClearance: CGFloat = 0
    @State private var isConfirmingClearHistory = false
    @State private var actionNotice: SearchActionFeedbackNotice?
    @State private var scrollOffsets = ScrollOffsets()
    private final class ScrollOffsets {
        var current: CGFloat = 0
        var saved: CGFloat?
    }
    private var horizontalInset: CGFloat {
        containerSize.width > 0
            ? AdaptiveLayoutPolicy.horizontalInset(
                for: containerSize.width, horizontalSizeClass: horizontalSizeClass,
                containerHeight: containerSize.height, adaptiveEnabled: true) : LibraryStore.standardPageHorizontalInset
    }
    private var discoveryColumnCount: Int {
        let base =
            containerSize.width > 0
            ? AdaptiveLayoutPolicy.searchDiscoveryColumnCount(
                containerWidth: containerSize.width, containerHeight: containerSize.height,
                horizontalSizeClass: horizontalSizeClass, adaptiveEnabled: true,
                padGridColumnDensity: padGridColumnDensity,
                userInterfaceIdiom: UIDevice.current.userInterfaceIdiom) : 2
        return SearchPresentationPolicy.effectiveColumnCount(
            baseColumnCount: base, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
    }
    private var resultColumnCount: Int {
        let base =
            containerSize.width > 0
            ? AdaptiveLayoutPolicy.listCardColumnCount(
                containerWidth: containerSize.width, containerHeight: containerSize.height,
                horizontalSizeClass: horizontalSizeClass, adaptiveEnabled: true,
                userInterfaceIdiom: UIDevice.current.userInterfaceIdiom) : 1
        return SearchPresentationPolicy.effectiveColumnCount(
            baseColumnCount: base, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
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
                if !viewModel.showsDiscovery { scopeBar.padding(.horizontal, -horizontalInset) }
                if viewModel.showsDiscovery {
                    discoveryContent
                } else if viewModel.results.isEmpty && viewModel.state.isLoading {
                    SearchLoadingContent(scope: viewModel.selectedScope, columnCount: resultColumnCount)
                } else if viewModel.showsEmptyResults {
                    EmptyStateView(
                        title: viewModel.emptyResultsTitle, systemImage: viewModel.selectedScope.systemImage,
                        message: "换个关键词或切换搜索类型试试。"
                    ).padding(.top, 10)
                } else {
                    resultsContent
                }
            }.adaptiveCenteredFeedContainer(
                maxWidth: AdaptiveLayoutPolicy.searchResultsMaxWidth, horizontalInset: horizontalInset,
                trailingChromeClearance: trailingChromeClearance
            ).padding(.bottom, 18)
        }.onGeometryChange(for: SearchListViewportGeometry.self) { geometry in
            SearchListViewportGeometry(
                safeSize: AdaptiveLayoutPolicy.gridViewportSize(for: geometry),
                trailingChromeClearance: AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: geometry))
        } action: { _, geometry in
            let rounded = CGSize(width: geometry.safeSize.width, height: geometry.safeSize.height.rounded(.down))
            if abs(rounded.width - containerSize.width) > 0.5 || abs(rounded.height - containerSize.height) > 0.5 {
                containerSize = rounded
            }
            if abs(trailingChromeClearance - geometry.trailingChromeClearance) > 0.5 {
                trailingChromeClearance = geometry.trailingChromeClearance
            }
        }.accessibilityIdentifier("search.results").scrollPosition($scrollPosition).onScrollGeometryChange(
            for: CGFloat.self
        ) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { _, offset in
            scrollOffsets.current = offset
        }.onScrollGeometryChange(for: SearchTitleScrollSample.self) { geometry in
            SearchTitleScrollSample(
                sum: geometry.contentOffset.y + geometry.contentInsets.top, insetsTop: geometry.contentInsets.top)
        } action: { _, sample in
            titleState?.update(
                scrollSum: sample.sum, insetsTop: sample.insetsTop, tracksRefreshInsetInflation: false)
        }.onDisappear { scrollOffsets.saved = scrollOffsets.current }.onAppear {
            if let saved = scrollOffsets.saved { scrollPosition.scrollTo(y: saved) }
        }.onChange(of: rootTabScrollRequest) { _, request in
            guard request != nil, scrollOffsets.current > 0.5 else { return }
            scrollOffsets.saved = nil
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.34)) { scrollPosition.scrollTo(edge: .top) }
        }.onChange(of: viewModel.query) { _, _ in resetScrollPosition() }.onChange(of: viewModel.selectedScope) {
            _, _ in resetScrollPosition()
        }.onChange(of: viewModel.selectedOrder) { _, _ in resetScrollPosition() }.contentMargins(
            .top, 0, for: .scrollContent
        ).scrollDismissesKeyboard(.immediately).scrollBounceBehavior(.always, axes: .vertical)
            .defersRemoteImageLoadsDuringFastScroll().duoCoverFullWidthContainer().background(Color(.systemGroupedBackground))
            .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)
            .overlay(alignment: .top) {
                if let notice = actionNotice {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { actionNotice = nil }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: notice.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(notice.isSuccess ? Color.green : Color.orange)
                                .accessibilityHidden(true)
                            Text(notice.message).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                                .lineLimit(2)
                        }.padding(.horizontal, 14).padding(.vertical, 10)
                            .frame(minHeight: SearchPresentationPolicy.minimumChipHeight)
                            .biliGlassEffect(in: Capsule())
                    }.buttonStyle(.plain)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                        .accessibilityLabel(notice.message)
                        .accessibilityHint("轻点关闭提示")
                        .accessibilityAction(named: "关闭提示") { actionNotice = nil }
                        .task(id: notice.id) {
                            AccessibilityNotification.Announcement(notice.message).post()
                            guard !UIAccessibility.isVoiceOverRunning, !UIAccessibility.isSwitchControlRunning else { return }
                            try? await Task.sleep(for: .seconds(notice.isSuccess ? 2.4 : 4.2))
                            guard !Task.isCancelled else { return }
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                if actionNotice?.id == notice.id { actionNotice = nil }
                            }
                        }
                }
            }
    }
    private func presentActionFeedback(isSuccess: Bool, message: String) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.26)) {
            actionNotice = SearchActionFeedbackNotice(isSuccess: isSuccess, message: message)
        }
    }
    private var scopeBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SearchScope.allCases) { scope in
                    let selected = scope == viewModel.selectedScope
                    Button {
                        Haptics.light()
                        Task { await viewModel.selectScope(scope) }
                    } label: {
                        HStack(spacing: 5) {
                            if selected { Image(systemName: scope.systemImage).accessibilityHidden(true) }
                            Text(scope.title).lineLimit(1)
                        }.font(.subheadline.weight(.semibold)).fixedSize(horizontal: true, vertical: false).padding(
                            .horizontal, 14
                        ).frame(minWidth: 44, minHeight: SearchPresentationPolicy.minimumChipHeight).foregroundStyle(
                            selected ? Color.white : Color.primary
                        ).background(selected ? appTintFillColor : Color(.secondarySystemGroupedBackground), in: Capsule())
                            .overlay {
                                if !selected {
                                    Capsule().stroke(Color(.separator).opacity(0.14), lineWidth: 0.6)
                                }
                            }.animation(reduceMotion ? nil : .smooth(duration: 0.22), value: selected)
                    }.buttonStyle(.plain).accessibilityLabel("搜索类型：\(scope.title)").accessibilityValue(
                        selected ? "已选中" : "未选中"
                    ).accessibilityAddTraits(selected ? [.isSelected] : []).accessibilityIdentifier(
                        "search.scope.\(scope.rawValue)")
                }
            }.padding(.horizontal, horizontalInset)
        }.padding(.vertical, 8).background(Color(.systemGroupedBackground))
    }
    private func resetScrollPosition() {
        scrollOffsets.saved = nil
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { scrollPosition.scrollTo(edge: .top) }
    }
    @ViewBuilder private var discoveryContent: some View {
        if viewModel.showsSuggestions {
            suggestionsCard
        } else {
            if !viewModel.searchHistory.isEmpty { searchHistorySection }
            if !showsHotSearches {
                if viewModel.searchHistory.isEmpty {
                    EmptyStateView(title: "开始搜索", systemImage: "magnifyingglass", message: "输入关键词后搜索内容。").padding(
                        .top, 10)
                }
            } else if viewModel.hotSearchState.isLoading {
                VStack(alignment: .leading, spacing: 12) {
                    Label("大家都在搜", systemImage: "flame.fill").font(.headline).labelStyle(.titleAndIcon).foregroundStyle(
                        .primary)
                    SkeletonLoadingContainer {
                        LazyVGrid(columns: discoveryColumns, spacing: 10) {
                            ForEach(0..<10, id: \.self) { _ in SkeletonBlock(height: 44, shape: .rounded(14)) }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel("正在加载热门搜索")
            } else if case .failed(let message) = viewModel.hotSearchState {
                VStack(alignment: .leading, spacing: 12) {
                    Label("大家都在搜", systemImage: "flame.fill").font(.headline).labelStyle(.titleAndIcon).foregroundStyle(
                        .primary)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("热门搜索加载失败").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        Button {
                            Haptics.light()
                            Task { await viewModel.loadHotSearch() }
                        } label: {
                            Text("重试").font(.subheadline.weight(.semibold)).padding(.horizontal, 14)
                                .frame(minHeight: SearchPresentationPolicy.minimumChipHeight)
                        }.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(appTintColor)
                    }.padding(14).background(
                        Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }.frame(maxWidth: .infinity, alignment: .leading)
            } else if viewModel.hotSearches.isEmpty {
                if viewModel.searchHistory.isEmpty {
                    EmptyStateView(title: "暂无热门搜索", systemImage: "magnifyingglass", message: "输入关键词后搜索。").padding(
                        .top, 10)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Label("大家都在搜", systemImage: "flame.fill").font(.headline).labelStyle(.titleAndIcon).foregroundStyle(
                        .primary)
                    LazyVGrid(columns: discoveryColumns, alignment: .leading, spacing: 10) {
                        ForEach(Array(viewModel.hotSearches.prefix(10).enumerated()), id: \.element.id) { index, item in
                            let rank = index + 1
                            Button {
                                Haptics.light()
                                Task { await viewModel.searchHotSearch(item) }
                            } label: {
                                HStack(spacing: 8) {
                                    if SearchPresentationPolicy.showsHotSearchRankNumbers {
                                        Text("\(rank)")
                                            .font(.caption.weight(.bold))
                                            .monospacedDigit()
                                            .foregroundStyle(
                                                SearchPresentationPolicy.isTopHotSearchRank(rank)
                                                    ? appTintColor : Color(.tertiaryLabel)
                                            )
                                            .frame(minWidth: 16, alignment: .center)
                                            .accessibilityHidden(true)
                                    }
                                    Text(item.showName ?? item.keyword).font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary).lineLimit(1).truncationMode(.tail)
                                    Spacer(minLength: 0)
                                }.padding(.horizontal, 12).frame(
                                    maxWidth: .infinity, minHeight: SearchPresentationPolicy.minimumChipHeight,
                                    alignment: .leading
                                ).background(Color(.secondarySystemGroupedBackground)).clipShape(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                ).overlay {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(
                                        Color(.separator).opacity(0.10), lineWidth: 0.6)
                                }
                            }.buttonStyle(SearchCardPressButtonStyle())
                                .accessibilityLabel("热门搜索第 \(rank) 名，\(item.showName ?? item.keyword)")
                        }
                    }.id(discoveryColumns.count)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    private var suggestionsCard: some View {
        let trimmedQuery = viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let entries = viewModel.displayedSuggestions
        return VStack(spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                if index > 0 { Divider().padding(.leading, 44) }
                SearchSuggestionRow(
                    entry: entry, query: trimmedQuery, index: index,
                    onSearch: {
                        onDismissKeyboard?()
                        Task { await viewModel.searchSuggestion(entry) }
                    },
                    onFill: {
                        viewModel.applySuggestionToQuery(entry.value)
                        onFocusSearch?()
                    })
            }
            if !trimmedQuery.isEmpty {
                if !entries.isEmpty { Divider().padding(.leading, 44) }
                Button {
                    onDismissKeyboard?()
                    Task { await viewModel.search(trimmedQuery) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass").font(.subheadline.weight(.medium)).frame(width: 20)
                        Text("搜索「\(trimmedQuery)」").font(.body).lineLimit(1)
                        Spacer(minLength: 8)
                    }.foregroundStyle(appTintColor).padding(.horizontal, 14).frame(
                        maxWidth: .infinity, minHeight: 46, alignment: .leading
                    ).contentShape(Rectangle())
                }.buttonStyle(SearchSuggestionRowButtonStyle()).accessibilityLabel("直接搜索 \(trimmedQuery)")
                    .accessibilityIdentifier("search.suggestion.direct")
            }
        }.background(
            Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        ).overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(
                Color(.separator).opacity(0.12), lineWidth: 0.6)
        }
    }
    private var searchHistorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("搜索历史", systemImage: "clock.arrow.circlepath").font(.headline).labelStyle(.titleAndIcon)
                Spacer()
                Button {
                    isConfirmingClearHistory = true
                } label: {
                    Text("清空").font(.footnote.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 10)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("search.history.clear")
            }.confirmationDialog("清空全部搜索历史？", isPresented: $isConfirmingClearHistory, titleVisibility: .visible) {
                Button("清空搜索历史", role: .destructive) { viewModel.clearSearchHistory() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("本地共 \(viewModel.searchHistory.count) 条搜索记录将被移除且无法恢复。")
            }
            PlaybackSettingsWrappingFlowLayout(spacing: 8, rowSpacing: 8) {
                ForEach(Array(viewModel.searchHistory.enumerated()), id: \.element) { index, keyword in
                    Button {
                        Haptics.light()
                        Task { await viewModel.searchHistoryItem(keyword) }
                    } label: {
                        Text(keyword).font(.subheadline).foregroundStyle(.primary).lineLimit(1).padding(.horizontal, 14)
                            .frame(minHeight: SearchPresentationPolicy.minimumChipHeight)
                            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                            .overlay { Capsule().stroke(Color(.separator).opacity(0.10), lineWidth: 0.6) }
                    }.buttonStyle(SearchCardPressButtonStyle()).contextMenu {
                        Button("填入搜索框", systemImage: "arrow.up.left") {
                            Haptics.light()
                            viewModel.applySuggestionToQuery(keyword)
                            onFocusSearch?()
                        }
                        Divider()
                        Button("删除此条记录", systemImage: "trash", role: .destructive) {
                            viewModel.removeSearchHistoryItem(keyword)
                        }
                    }.accessibilityLabel("搜索历史，\(keyword)").accessibilityIdentifier("search.history.item.\(index)")
                }
            }
        }
    }
    @ViewBuilder private var resultsContent: some View {
        let triggerIDs = SearchPaginationSentinel.triggerIDs(
            in: viewModel.results, window: SearchViewModel.paginationPrefetchWindow)
        if resultColumnCount > 1 {
            LazyVGrid(columns: resultColumns, alignment: .leading, spacing: 12) {
                ForEach(viewModel.results) { result in
                    SearchStructuredResultCard(result: result) { isSuccess, message in
                        presentActionFeedback(isSuccess: isSuccess, message: message)
                    }.onAppear {
                        if triggerIDs.contains(result.id) {
                            Task { await viewModel.loadMoreIfNeeded(current: result) }
                        }
                    }
                }
            }
        } else {
            ForEach(viewModel.results) { result in
                SearchStructuredResultCard(result: result) { isSuccess, message in
                    presentActionFeedback(isSuccess: isSuccess, message: message)
                }.onAppear {
                    if triggerIDs.contains(result.id) {
                        Task { await viewModel.loadMoreIfNeeded(current: result) }
                    }
                }
            }
        }
        if !viewModel.results.isEmpty {
            Color.clear.frame(height: 1).accessibilityHidden(true).onAppear {
                isPaginationVisible = true
                requestNextPage()
            }.onDisappear { isPaginationVisible = false }.onChange(of: viewModel.state.isLoading) { _, isLoading in
                if !isLoading { requestNextPage() }
            }
        }
        if viewModel.state.isLoading {
            SearchLoadingContent(
                scope: viewModel.selectedScope, count: max(4, resultColumnCount * 2), showsTitle: false,
                columnCount: resultColumnCount)
        } else if case .failed(let message) = viewModel.state, !viewModel.results.isEmpty {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("加载更多失败").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 8)
                Button {
                    Haptics.light()
                    Task { await viewModel.retryLoadMore() }
                } label: {
                    Text("重试").font(.subheadline.weight(.semibold)).padding(.horizontal, 14)
                        .frame(minHeight: SearchPresentationPolicy.minimumChipHeight)
                }.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(appTintColor)
            }.padding(14).background(
                Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else if !viewModel.hasMore, viewModel.state == .loaded, !viewModel.results.isEmpty {
            Text("已显示全部结果").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(
                .vertical, 10)
        }
    }
    private func requestNextPage() {
        guard isPaginationVisible, viewModel.state == .loaded else { return }
        Task { await viewModel.loadMoreIfNeeded(current: viewModel.results.last) }
    }
}

enum SearchPaginationSentinel {
    static func triggerIDs(in results: [SearchResultItem], window: Int = SearchViewModel.paginationPrefetchWindow)
        -> Set<String>
    {
        guard let last = results.last else { return [] }
        let safeWindow = max(1, window)
        let sentinel = results[max(0, results.count - safeWindow)]
        return sentinel.id == last.id ? [last.id] : [sentinel.id, last.id]
    }
}

private struct SearchSuggestionRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(configuration.isPressed ? Color(.tertiarySystemFill) : Color.clear)
    }
}

private struct SearchSuggestionRow: View {
    let entry: SearchSuggestionEntry
    let query: String
    let index: Int
    let onSearch: () -> Void
    let onFill: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            Button(action: onSearch) {
                HStack(spacing: 12) {
                    Image(systemName: entry.source == .history ? "clock" : "magnifyingglass").font(.subheadline)
                        .foregroundStyle(.secondary).frame(width: 20)
                    Text(
                        SearchSuggestionHighlightFormatter.attributedText(
                            value: entry.value, markup: entry.highlightedMarkup, query: query)
                    ).lineLimit(1)
                    Spacer(minLength: 8)
                }.padding(.leading, 14).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading).contentShape(
                    Rectangle())
            }.buttonStyle(SearchSuggestionRowButtonStyle()).accessibilityLabel("搜索建议：\(entry.value)")
                .accessibilityIdentifier("search.suggestion.item.\(index)")
            Button(action: onFill) {
                Image(systemName: "arrow.up.left").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).frame(
                    width: 44, height: 46
                ).contentShape(Rectangle())
            }.buttonStyle(SearchSuggestionRowButtonStyle()).accessibilityLabel("填入搜索框：\(entry.value)")
                .accessibilityIdentifier("search.suggestion.fill.\(index)")
        }
    }
}

private struct SearchStructuredResultCard: View {
    let result: SearchResultItem
    var onActionFeedback: ((Bool, String) -> Void)? = nil
    var body: some View {
        Group {
            switch result {
            case .video(let video):
                VideoRouteLink(video) { SearchVideoResultRow(video: video) }
                    .searchVideoContextMenu(video: video, onActionFeedback: onActionFeedback)
            default:
                SearchResultRouteRow(result: result, onActionFeedback: onActionFeedback)
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .compactVideoResultSurface(cornerRadius: 18).buttonStyle(.plain)
            }
        }
    }
}

struct SearchLoadingList: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    var body: some View {
        GeometryReader { proxy in
            let safeSize = AdaptiveLayoutPolicy.gridViewportSize(for: proxy)
            let trailingChromeClearance = AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: proxy)
            let horizontalInset =
                safeSize.width > 0
                ? AdaptiveLayoutPolicy.horizontalInset(
                    for: safeSize.width, horizontalSizeClass: horizontalSizeClass, containerHeight: safeSize.height,
                    adaptiveEnabled: true) : LibraryStore.standardPageHorizontalInset
            let columnCount =
                safeSize.width > 0
                ? AdaptiveLayoutPolicy.listCardColumnCount(
                    containerWidth: safeSize.width, containerHeight: safeSize.height,
                    horizontalSizeClass: horizontalSizeClass, adaptiveEnabled: true,
                    userInterfaceIdiom: UIDevice.current.userInterfaceIdiom) : 1
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    SearchLoadingContent(scope: .video, columnCount: columnCount)
                }.adaptiveCenteredFeedContainer(
                    maxWidth: AdaptiveLayoutPolicy.searchResultsMaxWidth, horizontalInset: horizontalInset,
                    trailingChromeClearance: trailingChromeClearance
                ).padding(.bottom, 18)
            }.duoCoverFullWidthContainer().contentMargins(.top, 0, for: .scrollContent).scrollDismissesKeyboard(.immediately).scrollBounceBehavior(
                .always, axes: .vertical
            ).background(Color(.systemGroupedBackground)).nativeTopScrollEdgeEffect()
        }
    }
}

struct SearchLoadingContent: View {
    var scope: SearchScope = .video
    var count = 8
    var showsTitle = true
    var columnCount = 1
    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 12), count: max(columnCount, 1)) }
    var body: some View {
        SkeletonLoadingContainer {
            VStack(alignment: .leading, spacing: showsTitle ? 16 : 12) {
                if showsTitle {
                    Label("正在搜索", systemImage: "magnifyingglass").font(.headline).labelStyle(.titleAndIcon)
                }
                if columnCount > 1 {
                    LazyVGrid(columns: columns, spacing: 12) { ForEach(0..<count, id: \.self) { _ in skeletonRow } }
                } else {
                    ForEach(0..<count, id: \.self) { _ in skeletonRow }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.allowsHitTesting(false)
    }
    @ViewBuilder private var skeletonRow: some View {
        switch scope {
        case .user: SearchNonVideoResultSkeletonRow(style: .user)
        case .bangumi, .movie: SearchNonVideoResultSkeletonRow(style: .media)
        case .article: SearchNonVideoResultSkeletonRow(style: .article)
        case .video: SearchVideoResultSkeletonRow()
        case .live: SearchVideoResultSkeletonRow(fixedCoverSize: CGSize(width: 140, height: 88))
        }
    }
}

private struct SearchNonVideoResultSkeletonRow: View {
    enum Style { case user, media, article }
    let style: Style
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            switch style {
            case .user: SkeletonBlock(width: 54, height: 54, shape: .circle)
            case .media: SkeletonBlock(width: 76, height: 102, shape: .rounded(10))
            case .article: SkeletonBlock(width: 78, height: 78, shape: .rounded(8))
            }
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
            }.frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .topLeading)
        }.padding(14).frame(maxWidth: .infinity, alignment: .topLeading).compactVideoResultSurface(cornerRadius: 18)
            .allowsHitTesting(false).accessibilityLabel("正在加载搜索结果")
    }
    private var minimumHeight: CGFloat {
        switch style {
        case .user: 58
        case .media: 102
        case .article: 78
        }
    }
}
