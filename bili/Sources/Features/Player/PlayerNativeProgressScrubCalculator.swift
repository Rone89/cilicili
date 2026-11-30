import SwiftUI

enum PlayerNativeProgressScrubCalculator {
    static let halfSpeedLiftThreshold: CGFloat = 32
    static let quarterSpeedLiftThreshold: CGFloat = 64

    static func progress(locationX: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return min(max(Double(locationX / width), 0), 1)
    }

    static func fineScrubScale(verticalLift: CGFloat) -> Double {
        if verticalLift >= quarterSpeedLiftThreshold {
            return 0.25
        }
        if verticalLift >= halfSpeedLiftThreshold {
            return 0.5
        }
        return 1.0
    }

    static func adjustedProgress(
        anchorProgress: Double,
        anchorX: CGFloat,
        currentX: CGFloat,
        width: CGFloat,
        scale: Double
    ) -> Double {
        guard width > 0 else { return 0 }
        let delta = Double((currentX - anchorX) / width) * scale
        return min(max(anchorProgress + delta, 0), 1)
    }
}
