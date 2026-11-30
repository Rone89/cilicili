import SwiftUI
import UIKit

struct VideoDetailInfoTitleText: View {
    let text: String
    let isExpanded: Bool

    static func resolvedLineLimit(isExpanded: Bool) -> Int? {
        isExpanded ? nil : 1
    }

    var body: some View {
        PlaybackDetailTitleText(
            text: text,
            lineLimit: Self.resolvedLineLimit(isExpanded: isExpanded)
        )
        .lineSpacing(2)
        .transaction { $0.animation = nil }
    }
}
