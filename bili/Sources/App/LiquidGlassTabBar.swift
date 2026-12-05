import SwiftUI

enum TopScrollEdgePolicy {
    static func usesSoftTopScrollEdge(inSheetContainer prefersSoftTopScrollEdgeEffect: Bool) -> Bool {
        prefersSoftTopScrollEdgeEffect
    }
    static func hidesNavigationBarBackground(inSheetContainer prefersSoftTopScrollEdgeEffect: Bool) -> Bool {
        !prefersSoftTopScrollEdgeEffect
    }
}

extension EnvironmentValues {
    @Entry var rootNavigationTitleHidden: Binding<Bool> = .constant(false)
    @Entry var prefersSoftTopScrollEdgeEffect = false
}

extension View {
    @ViewBuilder func rootFloatingTabBarContentPadding(extra: CGFloat = 0) -> some View {
        safeAreaPadding(.bottom, RootFloatingTabBarMetrics.contentBottomPadding + extra)
    }
    @ViewBuilder func nativeTopNavigationChrome() -> some View { toolbarBackground(.hidden, for: .navigationBar) }
    @ViewBuilder func rootNavigationTitle(_ title: String) -> some View { rootNavigationTitle(title) { EmptyView() } }
    @ViewBuilder func rootNavigationTitle<Accessory: View>(
        _ title: String, accessoryUsesFullWidth: Bool = false, @ViewBuilder accessory: @escaping () -> Accessory
    ) -> some View {
        modifier(
            RootFloatingNavigationTitleModifier(
                title: title, accessoryUsesFullWidth: accessoryUsesFullWidth, accessory: accessory))
    }
    @ViewBuilder func hiddenRootNavigationTitle(_ title: String) -> some View {
        navigationTitle(title).navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .navigationBar).toolbar {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
        }
    }
    @ViewBuilder func hiddenInlineNavigationTitle() -> some View {
        navigationTitle("").navigationBarTitleDisplayMode(.inline).toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
            }
    }
    @ViewBuilder func nativeTopScrollEdgeEffect(
        hidesRootNavigationTitle: Bool = true,
        navigationTitleHideDistance: CGFloat = TopScrollEdgeEffect.defaultNavigationTitleHideDistance
    ) -> some View {
        modifier(
            TopScrollEdgeEffect(
                hidesRootNavigationTitle: hidesRootNavigationTitle,
                navigationTitleHideDistance: navigationTitleHideDistance))
    }
    @ViewBuilder func softTopScrollEdgeContainer() -> some View {
        scrollEdgeEffectStyle(.soft, for: .top).toolbarBackground(.automatic, for: .navigationBar).environment(
            \.prefersSoftTopScrollEdgeEffect, true)
    }
    func nativeBottomScrollEdgeBlur(isEnabled: Bool = true) -> some View {
        scrollEdgeEffectStyle(isEnabled ? .soft : nil, for: .bottom)
    }
    func nativeBottomScrollEdgeBlurVisibility(isHidden: Bool) -> some View {
        scrollEdgeEffectHidden(isHidden, for: .bottom)
    }
    @ViewBuilder func biliGlassEffect<S: Shape>(
        tint: Color = Color(.systemBackground).opacity(0.18), interactive: Bool = false, in shape: S
    ) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
        }
    }
    @ViewBuilder func biliRegularGlassEffect<S: Shape>(interactive: Bool = false, in shape: S) -> some View {
        biliGlassEffect(interactive: interactive, in: shape)
    }
    @ViewBuilder func biliGlassButtonStyle(prominent: Bool = false) -> some View {
        if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
    }
    func biliLiquidGlassForeground(shadowOpacity: Double = 0.20) -> some View {
        foregroundStyle(.white).shadow(color: .black.opacity(min(max(shadowOpacity, 0), 1)), radius: 2.5, x: 0, y: 1)
    }
}

struct TopScrollEdgeEffect: ViewModifier {
    static let defaultNavigationTitleHideDistance: CGFloat = 18
    @Environment(\.isPresented) private var isPresented
    @Environment(\.prefersSoftTopScrollEdgeEffect) private var prefersSoftTopScrollEdgeEffect
    @Environment(\.rootNavigationTitleHidden) private var rootNavigationTitleHidden
    @State private var scrollState = ScrollState()
    let hidesRootNavigationTitle: Bool
    let navigationTitleHideDistance: CGFloat
    private final class ScrollState { var contentOffsetY: CGFloat = 0 }
    @ViewBuilder func body(content: Content) -> some View {
        let styled = content.scrollEdgeEffectStyle(
            TopScrollEdgePolicy.usesSoftTopScrollEdge(inSheetContainer: prefersSoftTopScrollEdgeEffect)
                ? .soft : .automatic, for: .top
        ).toolbarBackground(
            TopScrollEdgePolicy.hidesNavigationBarBackground(inSheetContainer: prefersSoftTopScrollEdgeEffect)
                ? .hidden : .automatic, for: .navigationBar
        ).nativeBottomScrollEdgeBlur()
        if hidesRootNavigationTitle {
            styled.onScrollGeometryChange(for: CGFloat.self) {
                $0.contentOffset.y
            } action: { _, contentOffsetY in
                scrollState.contentOffsetY = contentOffsetY
                updateNavigationTitleVisibility()
            }.onChange(of: navigationTitleHideDistance) { _, _ in updateNavigationTitleVisibility() }
        } else {
            styled
        }
    }
    private func updateNavigationTitleVisibility() {
        guard !isPresented else { return }
        let isHidden = scrollState.contentOffsetY > navigationTitleHideDistance
        guard rootNavigationTitleHidden.wrappedValue != isHidden else { return }
        withAnimation(.smooth(duration: 0.18)) { rootNavigationTitleHidden.wrappedValue = isHidden }
    }
}

private struct RootFloatingNavigationTitleModifier<Accessory: View>: ViewModifier {
    let title: String
    let accessoryUsesFullWidth: Bool
    let accessory: () -> Accessory
    @State private var isTitleHidden = false
    func body(content: Content) -> some View {
        content.environment(\.rootNavigationTitleHidden, $isTitleHidden).hiddenRootNavigationTitle(title).safeAreaBar(
            edge: .top, alignment: .leading, spacing: -4
        ) {
            Group {
                if accessoryUsesFullWidth {
                    ZStack {
                        HStack {
                            titleView
                            Spacer(minLength: 12)
                        }
                        accessoryView.frame(maxWidth: .infinity)
                    }
                } else {
                    HStack(alignment: .center, spacing: 12) {
                        titleView
                        Spacer(minLength: 12)
                        accessoryView
                    }
                }
            }.frame(maxWidth: .infinity, minHeight: 38, alignment: .leading).padding(.horizontal, 16).padding(.top, -6)
                .padding(.bottom, 3)
        }
    }
    private var titleView: some View {
        Text(title).font(.largeTitle.weight(.bold)).lineLimit(1).minimumScaleFactor(0.82).opacity(isTitleHidden ? 0 : 1)
            .scaleEffect(isTitleHidden ? 0.92 : 1, anchor: .leading).clipped()
    }
    private var accessoryView: some View {
        accessory().opacity(isTitleHidden ? 0 : 1).scaleEffect(isTitleHidden ? 0.92 : 1, anchor: .trailing)
            .allowsHitTesting(!isTitleHidden)
    }
}

enum RootFloatingTabBarMetrics { static let contentBottomPadding: CGFloat = 92 }
