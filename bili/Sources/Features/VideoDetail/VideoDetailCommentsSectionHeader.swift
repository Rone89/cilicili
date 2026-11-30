import SwiftUI

struct CommentsSectionHeader: View {
    @Environment(\.commentSectionHorizontalPadding) private var configuredHorizontalPadding

    @ObservedObject var store: VideoDetailCommentsRenderStore
    let style: CommentSectionStyle
    var openCommentComposer: (() -> Void)? = nil
    let selectCommentSort: (CommentSort) -> Void

    var body: some View {
        CommentsSectionHeaderContent(
            selectedSort: store.selectedSort,
            horizontalPadding: configuredHorizontalPadding ?? style.horizontalPadding,
            openCommentComposer: openCommentComposer,
            selectCommentSort: selectCommentSort
        )
    }
}

/// 值驱动的评论头部：UIKit 集合视图的 cell 里不依赖 `ObservableObject` 订阅，
/// 由外层在数据变化时重新配置 cell 并传入最新值。
struct CommentsSectionHeaderContent: View {
    let selectedSort: CommentSort
    let horizontalPadding: CGFloat
    var openCommentComposer: (() -> Void)? = nil
    let selectCommentSort: (CommentSort) -> Void

    var body: some View {
        CommentHeaderBar(
            selectedSort: selectedSort,
            onOpenCommentComposer: openCommentComposer,
            selectSort: selectCommentSort
        )
        .padding(.horizontal, horizontalPadding)
    }
}
