import SwiftUI

struct SearchLoadingList: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        GeometryReader { proxy in
            let safeSize = AdaptiveLayoutPolicy.safeContentSize(for: proxy)
            let trailingChromeClearance = AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: proxy)
            let horizontalInset = safeSize.width > 0
                ? AdaptiveLayoutPolicy.horizontalInset(
                    for: safeSize.width,
                    horizontalSizeClass: horizontalSizeClass,
                    containerHeight: safeSize.height,
                    adaptiveEnabled: true
                )
                : LibraryStore.standardPageHorizontalInset
            let columnCount = safeSize.width > 0
                ? AdaptiveLayoutPolicy.listCardColumnCount(
                    containerWidth: safeSize.width,
                    containerHeight: safeSize.height,
                    horizontalSizeClass: horizontalSizeClass,
                    adaptiveEnabled: true
                )
                : 1

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    SearchLoadingContent(scope: .video, columnCount: columnCount)
                }
                .adaptiveCenteredFeedContainer(
                    maxWidth: AdaptiveLayoutPolicy.searchResultsMaxWidth,
                    horizontalInset: horizontalInset,
                    trailingChromeClearance: trailingChromeClearance
                )
                .padding(.bottom, 18)
            }
            .contentMargins(.top, 0, for: .scrollContent)
            .scrollDismissesKeyboard(.immediately)
            .scrollBounceBehavior(.always, axes: .vertical)
            .background(Color(.systemBackground))
            .nativeTopScrollEdgeEffect()
        }
    }
}
