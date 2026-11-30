import SwiftUI

struct VideoDetailResolvedInfoContent: View {
    @ObservedObject var store: VideoDetailDescriptionRenderStore
    @Binding var isExpanded: Bool
    var allowsCollapse: Bool = true

    private var effectiveIsExpanded: Bool {
        !allowsCollapse || isExpanded
    }

    static func canToggleExpansion(
        allowsCollapse: Bool,
        presentation: VideoDetailInfoPresentation
    ) -> Bool {
        allowsCollapse && (
            presentation.hasDescriptionContent
                || presentation.titleText.contains(where: \.isNewline)
                || presentation.titleText.count > 12
        )
    }

    var body: some View {
        let presentation = VideoDetailInfoPresentation(store: store, isExpanded: effectiveIsExpanded)
        VStack(alignment: .leading, spacing: 6) {
            headerBlock(presentation: presentation)
                .zIndex(1)

            if effectiveIsExpanded && presentation.hasDescriptionContent {
                VideoDetailExpandedDescriptionText(descriptionText: presentation.descriptionText)
                    .padding(.top, 6)
                    .zIndex(0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(allowsCollapse ? .snappy(duration: 0.22) : nil, value: effectiveIsExpanded)
    }

    private func headerBlock(presentation: VideoDetailInfoPresentation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            titleRow(presentation: presentation)
                .commentCopyContextMenu(text: store.titleText, title: "复制标题")

            VideoDetailInfoMetadataRow(
                ownerName: presentation.ownerName,
                detailMetadataText: presentation.detailMetadataText,
                descriptionCopyText: presentation.hasDescriptionContent ? presentation.descriptionText : nil
            )
            .transaction { $0.animation = nil }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func titleRow(presentation: VideoDetailInfoPresentation) -> some View {
        if Self.canToggleExpansion(allowsCollapse: allowsCollapse, presentation: presentation) {
            expandableTitle(presentation: presentation)
        } else {
            VideoDetailInfoTitleText(text: presentation.titleText, isExpanded: effectiveIsExpanded)
        }
    }

    private func expandableTitle(presentation: VideoDetailInfoPresentation) -> some View {
        HStack(alignment: .top, spacing: 6) {
            VideoDetailInfoTitleText(text: presentation.titleText, isExpanded: effectiveIsExpanded)

            Button(action: toggleExpansion) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .rotationEffect(.degrees(effectiveIsExpanded ? 180 : 0))
                    .frame(width: 28, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(CommentPalette.tertiaryMeta)
            .accessibilityLabel(effectiveIsExpanded ? "收起视频详情" : "展开视频详情")
            .accessibilityIdentifier("ui.videoDetail.info.expandToggle")
        }
    }

    private func toggleExpansion() {
        withAnimation(.snappy(duration: 0.22)) {
            isExpanded.toggle()
        }
    }
}
