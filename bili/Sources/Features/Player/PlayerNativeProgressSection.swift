import SwiftUI

struct PlayerNativeProgressSection: View {
    let metrics: PlayerNativeControlMetrics
    let clock: PlayerPlaybackClock
    let canSeek: Bool
    let sliderVisualScale: CGFloat
    let style: PlayerNativeProgressStyle
    var reportsBoundsPreference: Bool = true
    let onScrubStart: (Double) -> Void
    let onScrubChanged: (Double) -> Void
    let onScrubEnded: (Double) -> Void
    let onScrubCancelled: () -> Void

    private var sectionHeight: CGFloat {
        style.usesEdgeToEdgeBottomAlignment
            ? PlayerNativeProgressSlider.bottomEdgeLayoutHeight
            : metrics.progressControlHeight
    }

    var body: some View {
        PlayerNativeProgressSlider(
            clock: clock,
            canSeek: canSeek,
            sliderVisualScale: sliderVisualScale,
            style: style,
            onScrubStart: onScrubStart,
            onScrubChanged: onScrubChanged,
            onScrubEnded: onScrubEnded,
            onScrubCancelled: onScrubCancelled
        )
        .frame(maxWidth: .infinity)
        .frame(height: sectionHeight)
        .modifier(PlayerProgressBoundsReporterModifier(isEnabled: reportsBoundsPreference))
        .accessibilityIdentifier("ui.player.progress")
    }
}

private struct PlayerProgressBoundsReporterModifier: ViewModifier {
    let isEnabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content.anchorPreference(key: PlayerProgressBoundsPreferenceKey.self, value: .bounds) { $0 }
        } else {
            content
        }
    }
}
