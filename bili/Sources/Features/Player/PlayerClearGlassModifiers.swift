import SwiftUI

extension View {
    @ViewBuilder
    func biliPlayerCompactGlassCircle(
        metrics: PlayerNativeControlMetrics,
        isEnabled: Bool = true
    ) -> some View {
        buttonStyle(.plain)
            .contentShape(Circle())
            .biliPlayerClearGlass(interactive: true, in: Circle(), isEnabled: isEnabled)
            .biliPlayerExpandedHitTarget(metrics: metrics)
    }

    @ViewBuilder
    func biliPlayerCompactGlassCapsule(
        metrics: PlayerNativeControlMetrics,
        isEnabled: Bool = true
    ) -> some View {
        buttonStyle(.plain)
            .contentShape(Capsule())
            .biliPlayerClearGlass(interactive: true, in: Capsule(), isEnabled: isEnabled)
            .biliPlayerExpandedHitTarget(metrics: metrics)
    }

    @ViewBuilder
    func biliPlayerClearGlass<S: Shape>(
        interactive: Bool,
        in shape: S,
        isEnabled: Bool = true
    ) -> some View {
        if isEnabled {
            modifier(BiliPlayerClearGlassModifier(interactive: interactive, shape: shape))
        } else {
            self
        }
    }

    func biliPlayerExpandedHitTarget(horizontal: CGFloat = 4, vertical: CGFloat = 8) -> some View {
        padding(.horizontal, horizontal)
            .padding(.vertical, vertical)
            .contentShape(Rectangle())
            .padding(.horizontal, -horizontal)
            .padding(.vertical, -vertical)
    }

    @ViewBuilder
    func biliPlayerExpandedHitTarget(metrics: PlayerNativeControlMetrics) -> some View {
        let horizontal = max((44 - metrics.controlHeight) / 2, 0)
        let vertical = max((44 - metrics.controlHeight) / 2, 0)
        if horizontal == 0 && vertical == 0 {
            self
        } else {
            biliPlayerExpandedHitTarget(horizontal: horizontal, vertical: vertical)
        }
    }
}

struct BiliPlayerGlassSheetBackground: View {
    var body: some View {
        Rectangle()
            .fill(Color.clear)
            .biliRegularGlassEffect(interactive: false, in: Rectangle())
    }
}

private struct BiliPlayerClearGlassModifier<GlassShape: Shape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let interactive: Bool
    let shape: GlassShape

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color.black.opacity(0.62), in: shape)
                .overlay {
                    shape.stroke(Color.white.opacity(0.24), lineWidth: 0.5)
                }
        } else if #available(iOS 26, *) {
            content.glassEffect(
                .clear
                    .interactive(interactive),
                in: shape
            )
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }
}
