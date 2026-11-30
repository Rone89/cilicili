import SwiftUI

struct PlayerNativeProgressGestureCaptureLayer: View {
    private struct FineScrubSession {
        var anchorProgress: Double
        var anchorX: CGFloat
        var startY: CGFloat
        var scale: Double
    }

    let isEnabled: Bool
    var verticalHitPadding: CGFloat = -8
    var usesFineScrubbing: Bool = false
    let onScrubChanged: (Double) -> Void
    let onScrubEnded: (Double) -> Void

    @State private var activeFineScrubSession: FineScrubSession?

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard isEnabled else { return }
                            onScrubChanged(resolvedScrubChangedProgress(for: value, width: proxy.size.width))
                        }
                        .onEnded { value in
                            if isEnabled {
                                onScrubEnded(resolvedScrubEndedProgress(for: value, width: proxy.size.width))
                            } else {
                                activeFineScrubSession = nil
                            }
                        }
                )
                .allowsHitTesting(isEnabled)
        }
        .padding(.vertical, verticalHitPadding)
        .onChange(of: isEnabled) { _, enabled in
            if !enabled {
                activeFineScrubSession = nil
            }
        }
        .onDisappear {
            activeFineScrubSession = nil
        }
    }

    private func resolvedScrubChangedProgress(for value: DragGesture.Value, width: CGFloat) -> Double {
        guard usesFineScrubbing else {
            return progress(for: value.location.x, width: width)
        }

        var session = activeFineScrubSession ?? FineScrubSession(
            anchorProgress: progress(for: value.startLocation.x, width: width),
            anchorX: value.startLocation.x,
            startY: value.startLocation.y,
            scale: 1.0
        )

        let verticalLift = max(0, session.startY - value.location.y)
        let newScale = PlayerNativeProgressScrubCalculator.fineScrubScale(verticalLift: verticalLift)
        let currentProgress = PlayerNativeProgressScrubCalculator.adjustedProgress(
            anchorProgress: session.anchorProgress,
            anchorX: session.anchorX,
            currentX: value.location.x,
            width: width,
            scale: session.scale
        )

        if newScale != session.scale {
            session.anchorProgress = currentProgress
            session.anchorX = value.location.x
            session.scale = newScale
            Haptics.light()
        }

        activeFineScrubSession = session
        return currentProgress
    }

    private func resolvedScrubEndedProgress(for value: DragGesture.Value, width: CGFloat) -> Double {
        defer { activeFineScrubSession = nil }
        guard usesFineScrubbing, let session = activeFineScrubSession else {
            return progress(for: value.location.x, width: width)
        }
        return PlayerNativeProgressScrubCalculator.adjustedProgress(
            anchorProgress: session.anchorProgress,
            anchorX: session.anchorX,
            currentX: value.location.x,
            width: width,
            scale: session.scale
        )
    }

    private func progress(for locationX: CGFloat, width: CGFloat) -> Double {
        PlayerNativeProgressScrubCalculator.progress(locationX: locationX, width: width)
    }
}
