import SwiftUI
import UIKit

private enum HomeFeedScrollAnchor {
    static let top = "home-feed-top"
}

enum HomeNativeRefreshLayout {
    static let revealDistance: CGFloat = 44

    static func targetOffsetY(restingTopOffsetY: CGFloat) -> CGFloat {
        restingTopOffsetY - revealDistance
    }
}

private struct HomeTitleScrollSample: Equatable {
    let sum: CGFloat
    let insetsTop: CGFloat
    let isAtTop: Bool
}

nonisolated private struct HomeFeedViewportGeometry: Equatable, Sendable {
    let safeWidth: CGFloat
    let viewportHeight: CGFloat
    let trailingChromeClearance: CGFloat
}

struct HomeFeedScrollView<FeedContent: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.rootTabScrollRequest) private var rootTabScrollRequest
    @Environment(\.feedChromeTitleState) private var chromeTitleState
    @State private var isAtTop = false
    @State private var trailingChromeClearance: CGFloat = 0
    @ObservedObject var viewModel: HomeViewModel
    @Binding var viewportState: HomeFeedViewportState
    @ObservedObject var scrollActions: HomeFeedScrollActions
    let nativeRefreshActionStore: HomeNativeRefreshActionStore
    let layout: HomeFeedLayout
    @ViewBuilder let feedContent: () -> FeedContent

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    HomeFeedScrollContent(
                        isShowingInitialPlaceholder: viewModel.videos.isEmpty && (viewModel.state == .idle || viewModel.state.isLoading),
                        isEmpty: viewModel.videos.isEmpty,
                        mode: viewModel.mode,
                        feedContent: feedContent
                    )
                }
                .padding(.top, 6)
                .padding(.trailing, trailingChromeClearance)
                .id(HomeFeedScrollAnchor.top)
                .background {
                    NativeFeedRefreshControlTrigger(
                        requestID: scrollActions.programmaticRefreshRequestID,
                        action: viewModel.refreshFromUserPull
                    )
                    .frame(width: 0, height: 0)
                }
                .background {
                    HomeNativeRefreshActionReader(
                        store: nativeRefreshActionStore
                    )
                }
                .background {
                    HomeScrollsToTopBehavior(
                        isEnabled: true
                    )
                    .frame(width: 0, height: 0)
                }
            }
            .modifier(HomeFeedBottomSafeAreaPadding(isRegularWidth: horizontalSizeClass == .regular))
            .contentMargins(.top, 0, for: .scrollContent)
            .onGeometryChange(for: HomeFeedViewportGeometry.self) { proxy in
                let safeSize = AdaptiveLayoutPolicy.safeContentSize(for: proxy)
                return HomeFeedViewportGeometry(
                    safeWidth: safeSize.width,
                    viewportHeight: safeSize.height,
                    trailingChromeClearance: AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: proxy)
                )
            } action: { geometry in
                var updatedState = scrollActions.updateFeedContainerWidth(geometry.safeWidth, state: viewportState)
                updatedState = scrollActions.updateViewportHeight(geometry.viewportHeight, state: updatedState)
                if updatedState != viewportState {
                    viewportState = updatedState
                }
                if abs(trailingChromeClearance - geometry.trailingChromeClearance) > 0.5 {
                    trailingChromeClearance = geometry.trailingChromeClearance
                }
            }
            .refreshable(action: viewModel.refreshFromUserPull)
            .onScrollGeometryChange(for: HomeTitleScrollSample.self) { geometry in
                let sum = geometry.contentOffset.y + geometry.contentInsets.top
                return HomeTitleScrollSample(
                    sum: sum,
                    insetsTop: geometry.contentInsets.top,
                    isAtTop: sum <= 0.5
                )
            } action: { _, sample in
                if isAtTop != sample.isAtTop {
                    isAtTop = sample.isAtTop
                }
                if sample.sum > 24 {
                    viewModel.markColdStartScrollInteractionIfNeeded()
                }
                chromeTitleState?.update(
                    scrollSum: sample.sum,
                    insetsTop: sample.insetsTop,
                    isRefreshing: viewModel.isRefreshing || viewModel.isUserRefreshing
                )
            }
            .onChange(of: rootTabScrollRequest) { _, request in
                guard request != nil else { return }
                if isAtTop, viewModel.mode == .recommend {
                    if !viewModel.isRefreshing, !viewModel.isUserRefreshing {
                        scrollActions.requestProgrammaticRefresh()
                    }
                } else {
                    scrollActions.requestScrollToTop()
                }
            }
            .scrollBounceBehavior(.always, axes: .vertical)
            .defersRemoteImageLoadsDuringFastScroll()
            .background(layout.homeFeedBackground)
            .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)
            .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: layout)
            .homeFeedScrollOverlays(
                viewModel: viewModel
            )
            .onChange(of: scrollActions.topScrollRequestID) { _, _ in
                scrollToTop(proxy, animated: scrollActions.topScrollRequestIsAnimated)
            }
            .transaction { transaction in
                if reduceMotion {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
        }
    }

    private func scrollToTop(_ proxy: ScrollViewProxy, animated: Bool) {
        chromeTitleState?.reset()
        if reduceMotion || !animated {
            proxy.scrollTo(HomeFeedScrollAnchor.top, anchor: .top)
        } else {
            withAnimation(.smooth(duration: 0.34)) {
                proxy.scrollTo(HomeFeedScrollAnchor.top, anchor: .top)
            }
        }
    }
}

private struct HomeScrollsToTopBehavior: UIViewRepresentable {
    let isEnabled: Bool

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        DispatchQueue.main.async { [weak view] in
            view?.enclosingScrollView?.scrollsToTop = isEnabled
        }
    }

    static func dismantleUIView(_ view: UIView, coordinator: ()) {
        view.enclosingScrollView?.scrollsToTop = true
    }
}

private struct HomeNativeRefreshActionReader: View {
    @Environment(\.refresh) private var refreshAction
    let store: HomeNativeRefreshActionStore

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .task {
                store.action = refreshAction
            }
            .onDisappear {
                store.action = nil
            }
    }
}

struct NativeFeedRefreshControlTrigger: UIViewRepresentable {
    let requestID: Int
    let action: @MainActor () async -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.update(
            requestID: requestID,
            sourceView: view,
            action: action
        )
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.cancel()
    }

    @MainActor
    final class Coordinator {
        private var lastRequestID = 0
        private var refreshTask: Task<Void, Never>?

        func update(
            requestID: Int,
            sourceView: UIView,
            action: @escaping @MainActor () async -> Void
        ) {
            guard requestID != lastRequestID else { return }
            lastRequestID = requestID
            guard requestID > 0, refreshTask == nil else { return }

            refreshTask = Task { @MainActor [weak self, weak sourceView] in
                defer { self?.refreshTask = nil }
                guard let sourceView,
                      let scrollView = await self?.findScrollView(from: sourceView),
                      let refreshControl = scrollView.refreshControl,
                      !refreshControl.isRefreshing
                else { return }

                let restingTopOffsetY = -scrollView.adjustedContentInset.top
                refreshControl.beginRefreshing()
                scrollView.layoutIfNeeded()
                let targetOffset = CGPoint(
                    x: scrollView.contentOffset.x,
                    y: HomeNativeRefreshLayout.targetOffsetY(
                        restingTopOffsetY: restingTopOffsetY
                    )
                )
                scrollView.setContentOffset(targetOffset, animated: true)

                try? await Task.sleep(for: .milliseconds(320))
                guard !Task.isCancelled else {
                    refreshControl.endRefreshing()
                    return
                }
                await action()
                refreshControl.endRefreshing()
            }
        }

        func cancel() {
            refreshTask?.cancel()
            refreshTask = nil
        }

        private func findScrollView(from sourceView: UIView) async -> UIScrollView? {
            for _ in 0..<8 {
                if let scrollView = sourceView.enclosingScrollView {
                    return scrollView
                }
                try? await Task.sleep(for: .milliseconds(40))
            }
            return nil
        }
    }
}

private struct HomeFeedBottomSafeAreaPadding: ViewModifier {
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

private extension UIView {
    var enclosingScrollView: UIScrollView? {
        var currentView = superview
        while let view = currentView {
            if let scrollView = view as? UIScrollView {
                return scrollView
            }
            currentView = view.superview
        }
        return nil
    }
}
