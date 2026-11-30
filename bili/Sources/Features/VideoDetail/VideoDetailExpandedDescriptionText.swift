import SwiftUI
import UIKit

struct VideoDetailExpandedDescriptionText: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let descriptionText: String

    var body: some View {
        BiliLinkedText(
            descriptionText,
            font: AppTypography.Role.videoDetailBody.uiFont(
                contentSizeCategory: dynamicTypeSize.uiContentSizeCategory
            ),
            textColor: CommentPalette.authorName,
            lineSpacing: 3.5
        )
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            VideoDetailTheme.surface,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .commentCopyContextMenu(text: descriptionText, title: "复制简介")
        .transition(.opacity)
    }
}
