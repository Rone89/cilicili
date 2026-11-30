import SwiftUI

extension HomeFeedLayout {
    var homeFeedBackground: Color {
        switch self {
        case .borderedSingleColumn, .borderedDoubleColumn:
            return Color(.systemGroupedBackground)
        case .singleColumn, .doubleColumn:
            return Color(.systemBackground)
        }
    }
}
