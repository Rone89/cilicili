import SwiftUI

struct RootNavigationTitleHiddenKey: EnvironmentKey {
    static let defaultValue = Binding<Bool>.constant(false)
}

enum TopScrollEdgePolicy {
    /// Modal sheets and embedded sheet overlays use explicit `.soft` top scroll
    /// edge blur because sheets have no system status bar edge effect (and
    /// `.automatic` renders no blur on titleless sheets), while full-screen
    /// root/pushed pages stay on `.automatic`. Both keep `.toolbarBackground(.hidden, for: .navigationBar)`
    /// for transparent Liquid Glass bar chrome.
    static func usesSoftTopScrollEdge(inSheetContainer prefersSoftTopScrollEdgeEffect: Bool) -> Bool {
        prefersSoftTopScrollEdgeEffect
    }

    static func hidesNavigationBarBackground(inSheetContainer _: Bool) -> Bool {
        true
    }
}

extension EnvironmentValues {
    var rootNavigationTitleHidden: Binding<Bool> {
        get { self[RootNavigationTitleHiddenKey.self] }
        set { self[RootNavigationTitleHiddenKey.self] = newValue }
    }

    @Entry var prefersSoftTopScrollEdgeEffect: Bool = false
}

extension View {
    @ViewBuilder
    func rootFloatingTabBarContentPadding(extra: CGFloat = 0) -> some View {
        safeAreaPadding(.bottom, RootFloatingTabBarMetrics.contentBottomPadding + extra)
    }

    @ViewBuilder
    func nativeTopNavigationChrome() -> some View {
        toolbarBackground(.hidden, for: .navigationBar)
    }

    @ViewBuilder
    func rootNavigationTitle(_ title: String) -> some View {
        rootNavigationTitle(title) {
            EmptyView()
        }
    }

    @ViewBuilder
    func rootNavigationTitle<Accessory: View>(
        _ title: String,
        accessoryUsesFullWidth: Bool = false,
        @ViewBuilder accessory: @escaping () -> Accessory
    ) -> some View {
        modifier(
            RootFloatingNavigationTitleModifier(
                title: title,
                accessoryUsesFullWidth: accessoryUsesFullWidth,
                accessory: accessory
            )
        )
    }

    @ViewBuilder
    func hiddenRootNavigationTitle(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Color.clear
                        .frame(width: 1, height: 1)
                        .accessibilityHidden(true)
                }
            }
    }

    @ViewBuilder
    func hiddenInlineNavigationTitle() -> some View {
        navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Color.clear
                        .frame(width: 1, height: 1)
                        .accessibilityHidden(true)
                }
            }
    }

    @ViewBuilder
    func nativeTopScrollEdgeEffect(
        hidesRootNavigationTitle: Bool = true,
        navigationTitleHideDistance: CGFloat = TopScrollEdgeEffect.defaultNavigationTitleHideDistance
    ) -> some View {
        modifier(
            TopScrollEdgeEffect(
                hidesRootNavigationTitle: hidesRootNavigationTitle,
                navigationTitleHideDistance: navigationTitleHideDistance
            )
        )
    }

    /// Restores the native iOS 26/27 `.soft` top scroll-edge progressive blur for
    /// modal sheets and embedded sheet overlays while keeping `.toolbarBackground(.hidden, for: .navigationBar)`
    /// uniform across sheets and full-screen pages.
    @ViewBuilder
    func softTopScrollEdgeContainer() -> some View {
        scrollEdgeEffectStyle(.soft, for: .top)
            .toolbarBackground(.hidden, for: .navigationBar)
            .environment(\.prefersSoftTopScrollEdgeEffect, true)
    }

    func nativeBottomScrollEdgeBlur(isEnabled: Bool = true) -> some View {
        modifier(BottomScrollEdgeBlur(isEnabled: isEnabled))
    }

    func nativeBottomScrollEdgeBlurVisibility(isHidden: Bool) -> some View {
        modifier(BottomScrollEdgeBlurVisibility(isHidden: isHidden))
    }

    @ViewBuilder
    func liquidGlassTabBarBackground(isDark: Bool = false) -> some View {
        self
    }

    @ViewBuilder
    func biliGlassEffect<S: Shape>(
        tint: Color = Color(.systemBackground).opacity(0.18),
        interactive: Bool = false,
        in shape: S
    ) -> some View {
        modifier(BiliGlassEffectModifier(tint: tint, interactive: interactive, shape: shape))
    }

    @ViewBuilder
    func biliRegularGlassEffect<S: Shape>(
        interactive: Bool = false,
        in shape: S
    ) -> some View {
        modifier(BiliRegularGlassEffectModifier(interactive: interactive, shape: shape))
    }

    @ViewBuilder
    func biliBottomTabGlassEffect<S: InsettableShape>(
        interactive: Bool = false,
        in shape: S
    ) -> some View {
        modifier(BiliBottomTabGlassEffectModifier(interactive: interactive, shape: shape))
    }

    @ViewBuilder
    func biliGlassButtonStyle(prominent: Bool = false) -> some View {
        modifier(BiliGlassButtonStyleModifier(prominent: prominent))
    }

    @ViewBuilder
    func biliPlayerGlassButtonStyle(prominent: Bool = false) -> some View {
        buttonBorderShape(.capsule)
            .biliGlassButtonStyle(prominent: prominent)
    }

    @ViewBuilder
    func biliPlayerYouTubePillStyle(prominent: Bool = false) -> some View {
        buttonStyle(.plain)
            .background {
                Capsule()
                    .fill(.black.opacity(prominent ? 0.48 : 0.34))
            }
            .overlay {
                Capsule()
                    .stroke(.white.opacity(prominent ? 0.12 : 0.08), lineWidth: 0.5)
            }
            .contentShape(Capsule())
    }

    func biliLiquidGlassForeground(shadowOpacity: Double = 0.20) -> some View {
        modifier(BiliLiquidGlassForegroundModifier(shadowOpacity: shadowOpacity))
    }
}

private struct BiliLiquidGlassForegroundModifier: ViewModifier {
    let shadowOpacity: Double

    private var foregroundColor: Color {
        .white
    }

    private var shadowColor: Color {
        .black
    }

    private var normalizedShadowOpacity: Double {
        min(max(shadowOpacity, 0), 1)
    }

    func body(content: Content) -> some View {
        content
            .foregroundStyle(foregroundColor)
            .shadow(
                color: shadowColor.opacity(normalizedShadowOpacity),
                radius: 2.5,
                x: 0,
                y: 1
            )
    }
}

private struct BiliGlassEffectModifier<GlassShape: Shape>: ViewModifier {
    let tint: Color
    let interactive: Bool
    let shape: GlassShape

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.glassEffect(
                .regular
                    .tint(tint)
                    .interactive(interactive),
                in: shape
            )
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }
}

private struct BiliRegularGlassEffectModifier<GlassShape: Shape>: ViewModifier {
    let interactive: Bool
    let shape: GlassShape

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.glassEffect(
                .regular
                    .tint(Color(.systemBackground).opacity(0.18))
                    .interactive(interactive),
                in: shape
            )
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }
}

private struct BiliBottomTabGlassEffectModifier<GlassShape: InsettableShape>: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let interactive: Bool
    let shape: GlassShape

    private var tabTint: Color {
        colorScheme == .dark
            ? .black.opacity(0.18)
            : Color(.systemBackground).opacity(0.16)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .glassEffect(
                    .regular
                        .tint(tabTint)
                        .interactive(interactive),
                    in: shape
                )
                .overlay {
                    shape.strokeBorder(Color.primary.opacity(0.04), lineWidth: 0.5)
                }
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .background(tabTint, in: shape)
                .overlay {
                    shape.strokeBorder(Color.primary.opacity(0.04), lineWidth: 0.5)
                }
        }
    }
}

private struct BiliGlassButtonStyleModifier: ViewModifier {
    let prominent: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if prominent {
            content
                .buttonStyle(.glassProminent)
        } else {
            content
                .buttonStyle(.glass)
        }
    }
}

/// Shared by vertical scrolling pages, including independently presented sheets.
/// Explicitly keeps `.soft` on `.bottom` because iOS 26/27 `.automatic` renders no
/// bottom progressive blur behind the floating Liquid Glass TabBar, whereas `.top`
/// uses `.automatic` for the system status bar.
private struct BottomScrollEdgeBlur: ViewModifier {
    let isEnabled: Bool

    func body(content: Content) -> some View {
        content.scrollEdgeEffectStyle(
            isEnabled ? .soft : nil,
            for: .bottom
        )
    }
}

/// Declare the destination's edge visibility before navigation begins, instead of
/// waiting for the system to infer it from the bottom bar after the transition.
private struct BottomScrollEdgeBlurVisibility: ViewModifier {
    let isHidden: Bool

    func body(content: Content) -> some View {
        content.scrollEdgeEffectHidden(isHidden, for: .bottom)
    }
}

struct TopScrollEdgeEffect: ViewModifier {
    static let defaultNavigationTitleHideDistance: CGFloat = 18

    @Environment(\.isPresented) private var isPresented
    @Environment(\.prefersSoftTopScrollEdgeEffect) private var prefersSoftTopScrollEdgeEffect
    @Environment(\.rootNavigationTitleHidden) private var rootNavigationTitleHidden
    @State private var scrollState = TopScrollEdgeEffectScrollState()
    let hidesRootNavigationTitle: Bool
    let navigationTitleHideDistance: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if hidesRootNavigationTitle {
            nativeStyledContent(content)
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    // contentOffset is already relative to the scroll view's resting content origin.
                    // Adding contentInsets.top treats the navigation bar safe area as an upward scroll
                    // during the first layout pass and hides every root title immediately.
                    geometry.contentOffset.y
                } action: { _, contentOffsetY in
                    scrollState.contentOffsetY = contentOffsetY
                    updateNavigationTitleVisibility()
                }
                .onChange(of: navigationTitleHideDistance) { _, _ in
                    updateNavigationTitleVisibility()
                }
        } else {
            nativeStyledContent(content)
        }
    }

    private func updateNavigationTitleVisibility() {
        guard !isPresented else { return }
        let isHidden = scrollState.contentOffsetY > navigationTitleHideDistance
        guard rootNavigationTitleHidden.wrappedValue != isHidden else { return }
        withAnimation(.smooth(duration: 0.18)) {
            rootNavigationTitleHidden.wrappedValue = isHidden
        }
    }

    @ViewBuilder
    private func nativeStyledContent(_ content: Content) -> some View {
        content
            .scrollEdgeEffectStyle(
                TopScrollEdgePolicy.usesSoftTopScrollEdge(
                    inSheetContainer: prefersSoftTopScrollEdgeEffect
                ) ? .soft : .automatic,
                for: .top
            )
            .toolbarBackground(
                TopScrollEdgePolicy.hidesNavigationBarBackground(
                    inSheetContainer: prefersSoftTopScrollEdgeEffect
                ) ? .hidden : .automatic,
                for: .navigationBar
            )
            .nativeBottomScrollEdgeBlur()
    }
}

private final class TopScrollEdgeEffectScrollState {
    var contentOffsetY: CGFloat = 0
}

private struct RootFloatingNavigationTitleModifier<Accessory: View>: ViewModifier {
    let title: String
    let accessoryUsesFullWidth: Bool
    let accessory: () -> Accessory
    @State private var isTitleHidden = false

    func body(content: Content) -> some View {
        content
            .environment(\.rootNavigationTitleHidden, $isTitleHidden)
            .hiddenRootNavigationTitle(title)
            .safeAreaBar(edge: .top, alignment: .leading, spacing: -4) {
                RootFloatingNavigationTitle(
                    title: title,
                    isTitleHidden: isTitleHidden,
                    accessoryUsesFullWidth: accessoryUsesFullWidth,
                    accessory: accessory
                )
            }
    }
}

private struct RootFloatingNavigationTitle<Accessory: View>: View {
    let title: String
    let isTitleHidden: Bool
    let accessoryUsesFullWidth: Bool
    let accessory: () -> Accessory

    @ViewBuilder
    var body: some View {
        Group {
            if accessoryUsesFullWidth {
                ZStack {
                    HStack {
                        titleView
                        Spacer(minLength: 12)
                    }

                    accessoryView
                        .frame(maxWidth: .infinity)
                }
            } else {
                HStack(alignment: .center, spacing: 12) {
                    titleView
                    Spacer(minLength: 12)
                    accessoryView
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, -6)
        .padding(.bottom, 3)
    }

    private var titleView: some View {
        Text(title)
            .font(.largeTitle.weight(.bold))
            .lineLimit(1)
            .minimumScaleFactor(0.82)
            .opacity(isTitleHidden ? 0 : 1)
            .scaleEffect(isTitleHidden ? 0.92 : 1, anchor: .leading)
            .clipped()
    }

    private var accessoryView: some View {
        accessory()
            .opacity(isTitleHidden ? 0 : 1)
            .scaleEffect(isTitleHidden ? 0.92 : 1, anchor: .trailing)
            .allowsHitTesting(!isTitleHidden)
    }
}

enum RootFloatingTabBarMetrics {
    static let contentBottomPadding: CGFloat = 92
}
