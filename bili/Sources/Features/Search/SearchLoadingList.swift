import SwiftUI

struct SearchLoadingList: View {
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                SearchLoadingContent(scope: .video)
            }
            .padding(.bottom, 18)
        }
        .standardPageHorizontalContentMargins(maxContentWidth: AdaptiveLayoutPolicy.searchResultsMaxWidth)
        .contentMargins(.top, 0, for: .scrollContent)
        .scrollDismissesKeyboard(.immediately)
        .scrollBounceBehavior(.always, axes: .vertical)
        .background(Color(.systemBackground))
        .nativeTopScrollEdgeEffect()
    }
}
