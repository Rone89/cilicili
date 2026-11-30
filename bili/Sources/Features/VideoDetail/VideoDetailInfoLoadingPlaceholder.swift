import SwiftUI

struct VideoDetailInfoLoadingPlaceholder: View {
    let titleText: String
    var isExpanded: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VideoDetailInfoTitleSkeleton()
            } else {
                VideoDetailInfoTitleText(text: titleText, isExpanded: isExpanded)
            }

            VideoDetailMetadataLoadingRow()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
