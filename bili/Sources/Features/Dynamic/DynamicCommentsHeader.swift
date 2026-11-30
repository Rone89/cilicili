import SwiftUI

struct DynamicCommentsHeader: View {
    @Binding var selectedSort: CommentSort
    var canCompose: Bool = true
    var openCommentComposer: (() -> Void)? = nil

    var body: some View {
        CommentHeaderBar(
            selectedSort: selectedSort,
            canCompose: canCompose,
            onOpenCommentComposer: openCommentComposer,
            selectSort: { selectedSort = $0 }
        )
    }
}
