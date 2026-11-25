import SwiftUI

struct SearchLoadingList: View {
    var body: some View {
        let horizontalInset = LibraryStore.standardPageHorizontalInset

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                SearchLoadingContent(scope: .video)
            }
            .padding(.horizontal, horizontalInset)
            .padding(.bottom, 18)
        }
        .contentMargins(.top, 0, for: .scrollContent)
        .scrollDismissesKeyboard(.immediately)
        .scrollBounceBehavior(.always, axes: .vertical)
        .background(Color(.systemBackground))
        .nativeTopScrollEdgeEffect()
    }
}
