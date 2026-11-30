import SwiftUI

struct HomeFeedScreenBody: View {
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.restrictsHomeFeedLayoutToAdaptiveGrid) private var restrictsHomeFeedLayoutToAdaptiveGrid
    @ObservedObject var viewModel: HomeViewModel
    @ObservedObject var runtimeSettings: HomeRuntimeSettingsStore
    let libraryStore: LibraryStore
    @Binding var viewportState: HomeFeedViewportState
    @Binding var detailPath: NavigationPath
    let contentActions: HomeFeedContentActions
    let actionStore: HomeFeedScreenActionStore
    let launchConfiguration: HomeFeedLaunchConfiguration

    var body: some View {
        let layout = effectiveLayout
        let layoutMetrics = viewportState.layoutMetrics(
            for: layout,
            standardHorizontalInset: libraryStore.standardPageHorizontalInset,
            horizontalSizeClass: horizontalSizeClass
        )
        let imagePrefetchProfile = HomeFeedCoverPrefetchProfile.make(
            layout: layout,
            metrics: layoutMetrics,
            displayScale: displayScale
        )

        HomeFeedScrollView(
            viewModel: viewModel,
            viewportState: $viewportState,
            scrollActions: actionStore.scroll,
            nativeRefreshActionStore: actionStore.nativeRefresh,
            layout: layout
        ) {
            HomeFeedContentSection(
                metrics: layoutMetrics,
                cells: viewModel.videoCells,
                lastSeenMarkerIndex: viewModel.lastSeenMarkerIndex,
                isLoadingMore: viewModel.state.isLoading && !viewModel.isRefreshing && !viewModel.isUserRefreshing,
                actions: contentActions,
                viewportHeight: viewportState.viewportHeight
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: imagePrefetchProfile.cacheIdentity) {
            viewModel.updateImagePrefetchProfile(imagePrefetchProfile)
        }
        .background(layout.homeFeedBackground)
        .overlay(alignment: .top) {
            HomeFeedTopBannerOverlay(
                viewModel: viewModel,
                onScrollToTop: {
                    actionStore.scroll.requestScrollToTop(animated: true)
                }
            )
        }
        .homeFeedScreenLifecycle(
            viewModel: viewModel,
            runtimeSettings: runtimeSettings,
            libraryStore: libraryStore,
            detailPath: $detailPath,
            configuration: lifecycleConfiguration
        )
    }

    private var effectiveLayout: HomeFeedLayout {
        let baseLayout = AdaptiveLayoutPolicy.effectiveHomeFeedLayout(
            runtimeSettings.homeFeedLayout,
            restrictsToAdaptiveGrid: restrictsHomeFeedLayoutToAdaptiveGrid
        )
        guard !restrictsHomeFeedLayoutToAdaptiveGrid, dynamicTypeSize.isAccessibilitySize else {
            return baseLayout
        }

        switch baseLayout {
        case .doubleColumn, .borderedDoubleColumn:
            return .singleColumn
        case .singleColumn, .borderedSingleColumn:
            return baseLayout
        }
    }

    private var lifecycleConfiguration: HomeFeedScreenLifecycleConfiguration {
        HomeFeedScreenLifecycleConfiguration(
            launchConfiguration: launchConfiguration,
            lifecycleActions: actionStore.lifecycle,
            detailOpenActions: actionStore.detailOpen
        )
    }
}

/// Liquid Glass pill notice supporting optional interactive undo on recommendation feedback.
private struct HomeFeedTopBannerOverlay: View {
    @ObservedObject var viewModel: HomeViewModel
    let onScrollToTop: () -> Void

    var body: some View {
        Group {
            if let notice = viewModel.recommendationFeedbackNotice {
                HomeRecommendationFeedbackNoticeView(
                    notice: notice,
                    isUndoing: viewModel.isSubmittingRecommendationFeedback,
                    onUndo: viewModel.canUndoRecommendationFeedback ? {
                        Task { await viewModel.undoLastRecommendationFeedback() }
                    } : nil
                )
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityIdentifier("home.recommendation.feedbackMessage")
            } else if viewModel.pendingColdStartFreshCount > 0 {
                HomeColdStartFreshFeedBanner(
                    count: viewModel.pendingColdStartFreshCount,
                    action: {
                        viewModel.applyPendingColdStartFreshVideos()
                        onScrollToTop()
                    }
                )
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityIdentifier("home.coldStart.freshFeedBanner")
            }
        }
        .animation(.smooth(duration: 0.24), value: viewModel.recommendationFeedbackNotice)
        .animation(.smooth(duration: 0.24), value: viewModel.pendingColdStartFreshCount > 0)
        .task(id: viewModel.recommendationFeedbackNotice) {
            guard viewModel.recommendationFeedbackNotice != nil else { return }
            let delaySeconds = viewModel.canUndoRecommendationFeedback ? 4 : 3
            do { try await Task.sleep(for: .seconds(delaySeconds)) } catch { return }
            viewModel.clearRecommendationFeedbackNotice()
        }
    }
}

enum HomeRecommendationFeedbackNotice: Equatable {
    case success(String)
    case failure(String)

    var message: String {
        switch self {
        case .success(let message), .failure(let message): message
        }
    }
}

struct HomeRecommendationFeedbackNoticeView: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let notice: HomeRecommendationFeedbackNotice
    var isUndoing = false
    var onUndo: (() -> Void)? = nil

    var body: some View {
        Group {
            switch notice {
            case .success(let message):
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(appTintColor)

                    Text(message)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if let onUndo {
                        Divider()
                            .frame(height: 14)

                        Button {
                            onUndo()
                        } label: {
                            Text("撤销")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(appTintColor)
                        }
                        .buttonStyle(.plain)
                        .disabled(isUndoing)
                        .accessibilityIdentifier("home.recommendation.undo")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .glassEffect(.regular.interactive(), in: Capsule())
                .accessibilityElement(children: .contain)
                .accessibilityLabel(message)
            case .failure(let message):
                VideoDetailNoticeLabel(message: message, systemImage: "info.circle")
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .glassEffect(.regular, in: Capsule())
                    .allowsHitTesting(false)
            }
        }
        .padding(.top, 10)
        .padding(.horizontal, 16)
    }
}

private struct HomeColdStartFreshFeedBanner: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up")
                    .font(.caption.weight(.bold))
                Text("有 \(count) 条新推荐")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .glassEffect(.regular.interactive(), in: Capsule())
        }
        .buttonStyle(.plain)
        .padding(.top, 10)
    }
}
