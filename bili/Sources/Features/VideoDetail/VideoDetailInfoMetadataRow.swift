import SwiftUI

struct VideoDetailInfoMetadataRow: View {
    let ownerName: String?
    let detailMetadataText: String
    let descriptionCopyText: String?

    init(
        ownerName: String? = nil,
        detailMetadataText: String,
        descriptionCopyText: String?
    ) {
        self.ownerName = ownerName
        self.detailMetadataText = detailMetadataText
        self.descriptionCopyText = descriptionCopyText
    }

    var body: some View {
        composedText
            .monospacedDigit()
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
            .commentCopyContextMenu(text: descriptionCopyText, title: "复制简介")
    }

    private var composedText: Text {
        if let ownerName, !ownerName.isEmpty {
            let prefix = Text(ownerName)
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(CommentPalette.authorName)
            guard !detailMetadataText.isEmpty else {
                return prefix
            }
            let suffix = Text(" · \(detailMetadataText)")
                .font(.caption)
                .foregroundStyle(CommentPalette.secondaryMeta)
            return prefix + suffix
        }

        return Text(detailMetadataText.isEmpty ? "视频详情" : detailMetadataText)
            .font(.caption)
            .foregroundStyle(CommentPalette.secondaryMeta)
    }
}
