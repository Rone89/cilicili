import SwiftUI

struct VideoDetailRelatedHeader: View {
    let isLoading: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider()

            HStack(spacing: VideoDetailRelatedStyle.headerSpacing) {
                Text("相关推荐")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                Spacer()

                if isLoading {
                    NativeLoadingIndicator()
                        .controlSize(.small)
                        .tint(.secondary)
                }
            }
        }
    }
}
