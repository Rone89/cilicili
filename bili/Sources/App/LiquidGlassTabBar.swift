import SwiftUI

enum TopScrollEdgePolicy {
    static func usesSoftTopScrollEdge(
        inSheetContainer prefersSoftTopScrollEdgeEffect: Bool,
        isPresented: Bool = false
    ) -> Bool {
        prefersSoftTopScrollEdgeEffect || isPresented
    }
    static func hidesNavigationBarBackground(
        inSheetContainer prefersSoftTopScrollEdgeEffect: Bool,
        isPresented: Bool = false
    ) -> Bool {
        !usesSoftTopScrollEdge(
            inSheetContainer: prefersSoftTopScrollEdgeEffect,
            isPresented: isPresented
        )
    }
}

nonisolated enum BottomScrollEdgeBlurPolicy: Sendable {
    static let storageKey = "cc.bili.display.bottomScrollEdgeBlurEnabled.v1"
    static let defaultIsEnabled = false

    static func usesSoftBottomEdgeEffect(settingEnabled: Bool, isPageEnabled: Bool) -> Bool {
        settingEnabled && isPageEnabled
    }

    static func isBottomEdgeEffectHidden(
        settingEnabled: Bool, isPageEnabled: Bool, explicitlyHidden: Bool = false
    ) -> Bool {
        explicitlyHidden || (isPageEnabled && !settingEnabled)
    }
}

extension EnvironmentValues {
    @Entry var rootNavigationTitleHidden: Binding<Bool> = .constant(false)
    @Entry var prefersSoftTopScrollEdgeEffect = false
    @Entry var usesBottomFloatingTabBar = false
    @Entry var bottomScrollEdgeBlurEnabled: Bool = BottomScrollEdgeBlurPolicy.defaultIsEnabled
}

extension View {
    @ViewBuilder func rootFloatingTabBarContentPadding(extra: CGFloat = 0) -> some View {
        safeAreaPadding(.bottom, RootFloatingTabBarMetrics.contentBottomPadding + extra)
    }
    @ViewBuilder func nativeTopNavigationChrome() -> some View {
        modifier(NativeTopNavigationChromeModifier())
    }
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
    @ViewBuilder func biliLiquidGlassForeground(shadowOpacity: Double = 0.20) -> some View {
        if shadowOpacity > 0 {
            foregroundStyle(.white).shadow(color: .black.opacity(min(shadowOpacity, 1)), radius: 2.5, x: 0, y: 1)
        } else {
            foregroundStyle(.white)
        }
    }
}

private struct NativeTopNavigationChromeModifier: ViewModifier {
    @Environment(\.isPresented) private var isPresented
    @Environment(\.prefersSoftTopScrollEdgeEffect) private var prefersSoftTopScrollEdgeEffect
    func body(content: Content) -> some View {
        content.toolbarBackground(
            TopScrollEdgePolicy.hidesNavigationBarBackground(
                inSheetContainer: prefersSoftTopScrollEdgeEffect,
                isPresented: isPresented
            ) ? .hidden : .automatic,
            for: .navigationBar
        )
    }
}

private struct NativeBottomScrollEdgeBlurModifier: ViewModifier {
    @Environment(\.bottomScrollEdgeBlurEnabled) private var settingEnabled
    let isEnabled: Bool
    func body(content: Content) -> some View {
        let usesSoft = BottomScrollEdgeBlurPolicy.usesSoftBottomEdgeEffect(
            settingEnabled: settingEnabled, isPageEnabled: isEnabled)
        let hidesBottom = BottomScrollEdgeBlurPolicy.isBottomEdgeEffectHidden(
            settingEnabled: settingEnabled, isPageEnabled: isEnabled)
        content
            .scrollEdgeEffectStyle(usesSoft ? .soft : nil, for: .bottom)
            .scrollEdgeEffectHidden(hidesBottom, for: .bottom)
    }
}

private struct NativeBottomScrollEdgeBlurVisibilityModifier: ViewModifier {
    @Environment(\.bottomScrollEdgeBlurEnabled) private var settingEnabled
    let isHidden: Bool
    func body(content: Content) -> some View {
        content.scrollEdgeEffectHidden(
            BottomScrollEdgeBlurPolicy.isBottomEdgeEffectHidden(
                settingEnabled: settingEnabled, isPageEnabled: true, explicitlyHidden: isHidden),
            for: .bottom)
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
    private final class ScrollState { var exceedsHideDistance = false }
    @ViewBuilder func body(content: Content) -> some View {
        let styled = content.scrollEdgeEffectStyle(
            TopScrollEdgePolicy.usesSoftTopScrollEdge(
                inSheetContainer: prefersSoftTopScrollEdgeEffect,
                isPresented: isPresented
            ) ? .soft : .automatic, for: .top
        ).toolbarBackground(
            TopScrollEdgePolicy.hidesNavigationBarBackground(
                inSheetContainer: prefersSoftTopScrollEdgeEffect,
                isPresented: isPresented
            ) ? .hidden : .automatic, for: .navigationBar
        ).nativeBottomScrollEdgeBlur()
        if hidesRootNavigationTitle {
            styled.onScrollGeometryChange(for: Bool.self) {
                $0.contentOffset.y > navigationTitleHideDistance
            } action: { _, exceeds in
                scrollState.exceedsHideDistance = exceeds
                updateNavigationTitleVisibility()
            }.onChange(of: navigationTitleHideDistance) { _, _ in updateNavigationTitleVisibility() }
        } else {
            styled
        }
    }
    private func updateNavigationTitleVisibility() {
        guard !isPresented else { return }
        let isHidden = scrollState.exceedsHideDistance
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
