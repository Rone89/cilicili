import Foundation
import SwiftUI

struct BiliPlayerSurfaceChromeState {
    let presentation: BiliPlayerPresentation
    let surfaceOverlay: AnyView?
    let rotationSnapshot, seekSnapshot, appBackgroundRecoverySnapshot: PlaybackTransitionSnapshot?
    let rotationFallbackCoverURL: URL?
    let rotationSnapshotOpacity, seekSnapshotOpacity, appBackgroundRecoverySnapshotOpacity: Double
    let constrainsRotationSnapshotToVideoAspect, showsPlayerLoadingChrome, isBuffering, isPlaying: Bool
    let hasPresentedPlayback, showsInlineLoadingProgress, isUserSeeking, showsActivePlaybackControls: Bool
    let playbackControlsOpacity: Double
    let playbackControlsAllowsHitTesting: Bool
    let topLeadingControlsAccessory, topCenterControlsAccessory, topTrailingControlsAccessory: AnyView?
    let isFullscreenActive: Bool
    let controlsBottomLift, controlsHorizontalInset: CGFloat
    let contentInsets: EdgeInsets
    let errorMessage: String?
}
