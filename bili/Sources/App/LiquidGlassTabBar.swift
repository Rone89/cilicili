import SwiftUI

enum TopScrollEdgePolicy {
    static func usesSoftTopScrollEdge(inSheetContainer prefersSoftTopScrollEdgeEffect: Bool) -> Bool {
        prefersSoftTopScrollEdgeEffect
    }
    static func hidesNavigationBarBackground(inSheetContainer prefersSoftTopScrollEdgeEffect: Bool) -> Bool {
        !prefersSoftTopScrollEdgeEffect
    }
}

nonisolated enum BottomScrollEdgeEffectStyle: String, CaseIterable, Hashable, Identifiable, Codable, Sendable {
    case soft
    case automatic
    case hidden

    static let storageKey = "cc.bili.display.bottomScrollEdgeEffectStyle.v1"
    static let defaultValue: Self = .soft

    var id: String { rawValue }

    var title: String {
        switch self {
        case .soft: "Soft（柔和雾化）"
        case .automatic: "Automatic（系统默认）"
        case .hidden: "关闭（去掉底部雾化）"
        }
    }

    var detail: String {
        switch self {
        case .soft: "底部叠加柔和渐隐雾化带（当前默认），底栏对比更稳，但玻璃透色稍弱。"
        case .automatic: "交由系统按滚动容器自动决定底部边缘模糊样式。"
        case .hidden: "隐藏底部边缘模糊渐隐，让封面与内容直接穿过 Liquid Glass 底部栏，玻璃更清透。"
        }
    }

    static func normalized(_ rawValue: String?) -> Self {
        guard let rawValue, let value = Self(rawValue: rawValue) else { return defaultValue }
        return value
    }

    nonisolated enum ResolvedEdgeStyle: Equatable, Sendable {
        case soft
        case automatic
        case none
    }

    func resolvedEdgeStyle(isEnabled: Bool) -> ResolvedEdgeStyle {
        guard isEnabled else { return .none }
        switch self {
        case .soft: return .soft
        case .automatic: return .automatic
        case .hidden: return .none
        }
    }

    func isBottomScrollEdgeHidden(explicitlyHidden: Bool = false) -> Bool {
        explicitlyHidden || self == .hidden
    }
}

extension EnvironmentValues {
    @Entry var rootNavigationTitleHidden: Binding<Bool> = .constant(false)
    @Entry var prefersSoftTopScrollEdgeEffect = false
    @Entry var usesBottomFloatingTabBar = false
    @Entry var bottomScrollEdgeEffectStyle: BottomScrollEdgeEffectStyle = .defaultValue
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
    @ViewBuilder func visibleInlineNavigationTitle(_ title: String) -> some View {
        navigationTitle(title).navigationBarTitleDisplayMode(.inline)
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
        modifier(NativeBottomScrollEdgeBlurModifier(isEnabled: isEnabled))
    }
    func nativeBottomScrollEdgeBlurVisibility(isHidden: Bool) -> some View {
        modifier(NativeBottomScrollEdgeBlurVisibilityModifier(isHidden: isHidden))
    }
    @ViewBuilder func biliGlassEffect<S: Shape>(
        tint: Color? = nil, interactive: Bool = false, in shape: S
    ) -> some View {
        modifier(BiliAdaptiveGlassModifier(tint: tint, interactive: interactive, shape: shape))
    }
    @ViewBuilder func biliRegularGlassEffect<S: Shape>(interactive: Bool = false, in shape: S) -> some View {
        biliGlassEffect(interactive: interactive, in: shape)
    }
    @ViewBuilder func biliGlassButtonStyle(prominent: Bool = false) -> some View {
        modifier(BiliAdaptiveGlassButtonModifier(prominent: prominent))
    }
    func biliLiquidGlassForeground(shadowOpacity: Double = 0.20) -> some View {
        foregroundStyle(.white).shadow(color: .black.opacity(min(max(shadowOpacity, 0), 1)), radius: 2.5, x: 0, y: 1)
    }
}

private struct NativeBottomScrollEdgeBlurModifier: ViewModifier {
    @Environment(\.bottomScrollEdgeEffectStyle) private var style
    let isEnabled: Bool
    private var resolvedStyle: ScrollEdgeEffectStyle? {
        switch style.resolvedEdgeStyle(isEnabled: isEnabled) {
        case .soft: return .soft
        case .automatic: return .automatic
        case .none: return nil
        }
    }
    func body(content: Content) -> some View {
        content
            .scrollEdgeEffectStyle(resolvedStyle, for: .bottom)
            .scrollEdgeEffectHidden(isEnabled ? style.isBottomScrollEdgeHidden() : false, for: .bottom)
    }
}

private struct NativeBottomScrollEdgeBlurVisibilityModifier: ViewModifier {
    @Environment(\.bottomScrollEdgeEffectStyle) private var style
    let isHidden: Bool
    func body(content: Content) -> some View {
        content.scrollEdgeEffectHidden(style.isBottomScrollEdgeHidden(explicitlyHidden: isHidden), for: .bottom)
    }
}

nonisolated enum BiliAdaptiveGlassPolicy: Equatable {
    case liquidGlass
    case opaqueHighContrast
    static func resolve(
        reduceTransparency: Bool, colorSchemeContrast: ColorSchemeContrast
    ) -> Self {
        (reduceTransparency || colorSchemeContrast == .increased) ? .opaqueHighContrast : .liquidGlass
    }
}

private struct BiliAdaptiveGlassModifier<GlassShape: Shape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.colorScheme) private var colorScheme
    let tint: Color?
    let interactive: Bool
    let shape: GlassShape
    @ViewBuilder func body(content: Content) -> some View {
        switch BiliAdaptiveGlassPolicy.resolve(
            reduceTransparency: reduceTransparency, colorSchemeContrast: colorSchemeContrast
        ) {
        case .opaqueHighContrast:
            let base = Color(
                uiColor: colorScheme == .dark ? .tertiarySystemGroupedBackground : .secondarySystemGroupedBackground)
            let border = Color(uiColor: .separator).opacity(colorScheme == .dark ? 0.58 : 0.44)
            content.background {
                ZStack {
                    shape.fill(base)
                    if let tint { shape.fill(tint.opacity(0.18)) }
                }
            }.overlay { shape.stroke(border, lineWidth: 1) }
        case .liquidGlass:
            if #available(iOS 26, *) {
                if let tint {
                    content.glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
                } else {
                    content.glassEffect(.regular.interactive(interactive), in: shape)
                }
            } else {
                content.background(.ultraThinMaterial, in: shape)
            }
        }
    }
}

private struct BiliAdaptiveGlassButtonModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let prominent: Bool
    @ViewBuilder func body(content: Content) -> some View {
        switch BiliAdaptiveGlassPolicy.resolve(
            reduceTransparency: reduceTransparency, colorSchemeContrast: colorSchemeContrast
        ) {
        case .opaqueHighContrast:
            if prominent { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) }
        case .liquidGlass:
            if prominent { content.buttonStyle(.glassProminent) } else { content.buttonStyle(.glass) }
        }
    }
}

struct TopScrollEdgeEffect: ViewModifier {
    static let defaultNavigationTitleHideDistance: CGFloat = 18
    @Environment(\.isPresented) private var isPresented
    @Environment(\.prefersSoftTopScrollEdgeEffect) private var prefersSoftTopScrollEdgeEffect
    @Environment(\.rootNavigationTitleHidden) private var rootNavigationTitleHidden
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        if reduceMotion {
            rootNavigationTitleHidden.wrappedValue = isHidden
        } else {
            withAnimation(.smooth(duration: 0.18)) { rootNavigationTitleHidden.wrappedValue = isHidden }
        }
    }
}

private struct RootFloatingNavigationTitleModifier<Accessory: View>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
            .scaleEffect(isTitleHidden && !reduceMotion ? 0.92 : 1, anchor: .leading).clipped()
    }
    private var accessoryView: some View {
        accessory().opacity(isTitleHidden ? 0 : 1)
            .scaleEffect(isTitleHidden && !reduceMotion ? 0.92 : 1, anchor: .trailing)
            .allowsHitTesting(!isTitleHidden)
    }
}

enum RootFloatingTabBarMetrics { static let contentBottomPadding: CGFloat = 92 }
