import Combine
import SwiftUI
import UIKit

struct AppSheetCloseButton: View {
    let action: () -> Void
    var accessibilityLabel: String = "关闭"
    var accessibilityIdentifier: String = ""

    var body: some View {
        Button(action: action) {
            Label(accessibilityLabel, systemImage: "xmark")
        }
        .tint(.primary)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

struct AppSheetBackButton: View {
    let action: () -> Void
    var accessibilityLabel: String = "返回"
    var accessibilityIdentifier: String = ""

    var body: some View {
        Button(action: action) {
            Label(accessibilityLabel, systemImage: "chevron.backward")
        }
        .tint(.primary)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

private struct AppNativeSheetRootChromeModifier<TrailingContent: View>: ViewModifier {
    @Environment(\.usesSplitCommentsTopBarChrome) private var usesSplitCommentsTopBarChrome
    let title: String
    let closeAccessibilityIdentifier: String
    let onClose: () -> Void
    let trailingContent: TrailingContent

    @ViewBuilder
    func body(content: Content) -> some View {
        let base = content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .softTopScrollEdgeContainer()
            .nativeBottomScrollEdgeBlur(isEnabled: false)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    AppSheetCloseButton(
                        action: onClose,
                        accessibilityIdentifier: closeAccessibilityIdentifier
                    )
                }
                ToolbarItem(placement: .topBarTrailing) {
                    trailingContent
                        .tint(.primary)
                }
            }
            .toolbarVisibility(.hidden, for: .bottomBar)
            .applyManagedStackedBelowVideoDetents()
            .background {
                AppDuoSheetNeutralizerTrigger()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
        if usesSplitCommentsTopBarChrome {
            base.ignoresSafeArea(.container, edges: .trailing)
        } else {
            base
        }
    }
}

private struct AppNativeSheetRootCloseOnlyChromeModifier: ViewModifier {
    @Environment(\.usesSplitCommentsTopBarChrome) private var usesSplitCommentsTopBarChrome
    let title: String
    let closeAccessibilityIdentifier: String
    let onClose: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        let base = content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .softTopScrollEdgeContainer()
            .nativeBottomScrollEdgeBlur(isEnabled: false)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    AppSheetCloseButton(
                        action: onClose,
                        accessibilityIdentifier: closeAccessibilityIdentifier
                    )
                }
            }
            .toolbarVisibility(.hidden, for: .bottomBar)
            .applyManagedStackedBelowVideoDetents()
            .background {
                AppDuoSheetNeutralizerTrigger()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
        if usesSplitCommentsTopBarChrome {
            base.ignoresSafeArea(.container, edges: .trailing)
        } else {
            base
        }
    }
}

private struct AppNativeSheetSubpageChromeModifier<TrailingContent: View>: ViewModifier {
    let title: String
    let backAccessibilityIdentifier: String
    let onBack: () -> Void
    let trailingContent: TrailingContent

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .softTopScrollEdgeContainer()
            .nativeBottomScrollEdgeBlur(isEnabled: false)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    AppSheetBackButton(
                        action: onBack,
                        accessibilityIdentifier: backAccessibilityIdentifier
                    )
                }
                ToolbarItem(placement: .topBarTrailing) {
                    trailingContent
                        .tint(.primary)
                }
            }
            .toolbarVisibility(.hidden, for: .bottomBar)
            .applyManagedStackedBelowVideoDetents()
            .background {
                AppDuoSheetNeutralizerTrigger()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
    }
}

private struct AppNativeSheetSubpageBackOnlyChromeModifier: ViewModifier {
    let title: String
    let backAccessibilityIdentifier: String
    let onBack: () -> Void

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .softTopScrollEdgeContainer()
            .nativeBottomScrollEdgeBlur(isEnabled: false)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    AppSheetBackButton(
                        action: onBack,
                        accessibilityIdentifier: backAccessibilityIdentifier
                    )
                }
            }
            .toolbarVisibility(.hidden, for: .bottomBar)
            .applyManagedStackedBelowVideoDetents()
            .background {
                AppDuoSheetNeutralizerTrigger()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
    }
}

nonisolated enum AppSheetAppearancePolicy {
    static func resolvedColorScheme(
        appContentColorScheme: ColorScheme?,
        inheritedColorScheme: ColorScheme
    ) -> ColorScheme {
        appContentColorScheme ?? inheritedColorScheme
    }

    static func resolvedColorScheme(
        appearanceMode: AppAppearanceMode,
        appContentColorScheme: ColorScheme?,
        inheritedColorScheme: ColorScheme
    ) -> ColorScheme {
        appearanceMode.preferredColorScheme ?? appContentColorScheme ?? inheritedColorScheme
    }

    static func userInterfaceStyle(for colorScheme: ColorScheme) -> UIUserInterfaceStyle {
        colorScheme == .dark ? .dark : .light
    }
}

private struct AppSheetAppearanceBridge: UIViewRepresentable {
    let colorScheme: ColorScheme

    func makeUIView(context _: Context) -> BridgeView {
        BridgeView(colorScheme: colorScheme)
    }

    func updateUIView(_ uiView: BridgeView, context _: Context) {
        uiView.colorScheme = colorScheme
        uiView.applyAppearanceIfNeeded()
    }

    final class BridgeView: UIView {
        var colorScheme: ColorScheme

        init(colorScheme: ColorScheme) {
            self.colorScheme = colorScheme
            super.init(frame: .zero)
            backgroundColor = .clear
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            applyAppearanceIfNeeded()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyAppearanceIfNeeded()
            DispatchQueue.main.async { [weak self] in
                self?.applyAppearanceIfNeeded()
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            applyAppearanceIfNeeded()
        }

        func applyAppearanceIfNeeded() {
            guard let presentedVC = enclosingPresentedController() else { return }
            let targetStyle = AppSheetAppearancePolicy.userInterfaceStyle(for: colorScheme)
            if presentedVC.overrideUserInterfaceStyle != targetStyle {
                presentedVC.overrideUserInterfaceStyle = targetStyle
            }
            if let presentedRootView = presentedVC.viewIfLoaded,
               presentedRootView.overrideUserInterfaceStyle != targetStyle
            {
                presentedRootView.overrideUserInterfaceStyle = targetStyle
            }
            if let presentationController = presentedVC.presentationController {
                if let containerView = presentationController.containerView,
                   containerView.overrideUserInterfaceStyle != targetStyle
                {
                    containerView.overrideUserInterfaceStyle = targetStyle
                }
                if let presentedView = presentationController.presentedView,
                   presentedView.overrideUserInterfaceStyle != targetStyle
                {
                    presentedView.overrideUserInterfaceStyle = targetStyle
                }
            }
        }

        private func enclosingPresentedController() -> UIViewController? {
            var responder: UIResponder? = self
            while let current = responder {
                if let vc = current as? UIViewController {
                    var cursor: UIViewController? = vc
                    while let ancestor = cursor {
                        if ancestor.presentingViewController != nil {
                            return ancestor
                        }
                        cursor = ancestor.parent
                    }
                    return nil
                }
                responder = current.next
            }
            return nil
        }
    }
}

private struct AppSynchronizedSheetAppearanceModifier: ViewModifier {
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    let explicitColorScheme: ColorScheme?

    func body(content: Content) -> some View {
        let resolvedScheme = explicitColorScheme
            ?? AppSheetAppearancePolicy.resolvedColorScheme(
                appContentColorScheme: appContentColorScheme,
                inheritedColorScheme: inheritedColorScheme
            )
        content
            .environment(\.colorScheme, resolvedScheme)
            .environment(\.appContentColorScheme, resolvedScheme)
            .preferredColorScheme(resolvedScheme)
            .background {
                AppSheetAppearanceBridge(colorScheme: resolvedScheme)
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
    }
}

private struct AppNativeNonVideoSheetSizingModifier: ViewModifier {
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.appVideoSheetContext) private var videoSheetContext
    @Environment(\.videoDetailSplitColumnOverlay) private var splitColumnOverlay
    let kind: AppSheetPresentationKind
    let wideSizing: AppNonVideoWideSizing
    let shortContentFraction: CGFloat

    func body(content: Content) -> some View {
        let resolvedScheme = AppSheetAppearancePolicy.resolvedColorScheme(
            appContentColorScheme: appContentColorScheme,
            inheritedColorScheme: inheritedColorScheme
        )
        let activeContext = splitColumnOverlay?.videoSheetContext ?? videoSheetContext
        let detents = AppSheetSizingPolicy.resolveDetents(
            kind: kind,
            belowVideoHeight: nil,
            shortContentFraction: shortContentFraction,
            maxFraction: activeContext.portraitVideoSheetMaxFraction
        )
        let styled = content
            .softTopScrollEdgeContainer()
            .appSynchronizedSheetAppearance(colorScheme: resolvedScheme)
            .presentationDetents(detents)
            .presentationDragIndicator(.visible)
        switch wideSizing {
        case .form:
            styled.presentationSizing(.form)
        case .page:
            styled.presentationSizing(.page)
        }
    }
}

private struct AppAdaptiveVideoSheetPresentedModifier<SheetContent: View>: ViewModifier {
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Binding var isPresented: Bool
    let context: AppVideoSheetContext
    let kind: AppSheetPresentationKind
    let allowBackgroundInteraction: Bool
    let handlesInspector: Bool
    let shortContentFraction: CGFloat
    let customDetents: Set<PresentationDetent>?
    let sheetContent: () -> SheetContent

    func body(content: Content) -> some View {
        let resolvedSheetColorScheme = AppSheetAppearancePolicy.resolvedColorScheme(
            appContentColorScheme: appContentColorScheme,
            inheritedColorScheme: inheritedColorScheme
        )
        let belowHeight = context.belowVideoDetentHeight
        let portraitMaxFraction = context.portraitVideoSheetMaxFraction
        let detents = customDetents ?? AppSheetSizingPolicy.resolveDetents(
            kind: kind,
            belowVideoHeight: belowHeight,
            shortContentFraction: shortContentFraction,
            maxFraction: portraitMaxFraction
        )
        let interactionDetent: PresentationDetent? =
            belowHeight.map { .height($0) }
            ?? portraitMaxFraction.flatMap { fraction in
                let maxDetent = PresentationDetent.fraction(fraction)
                return detents.contains(maxDetent) ? maxDetent : .medium
            }

        let sheetIsPresented = Binding<Bool>(
            get: { context.wideMode == .sheet && isPresented },
            set: { newValue in if !newValue { isPresented = false } }
        )
        let popoverIsPresented = Binding<Bool>(
            get: { context.wideMode == .popover && isPresented },
            set: { newValue in if !newValue { isPresented = false } }
        )
        let anchorX = max(context.playerCenterX, 1)
        let anchorY = max(context.playerBottomY, 1)
        let popoverHeight = AppSheetSizingPolicy.widePopoverHeight(
            kind: kind,
            containerHeight: context.containerHeight,
            playerBottomY: context.playerBottomY,
            bottomSafeAreaInset: context.bottomSafeAreaInset
        )

        let base = content
            .sheet(isPresented: sheetIsPresented) {
                let sheetBody = sheetContent()
                    .softTopScrollEdgeContainer()
                    .appSynchronizedSheetAppearance(colorScheme: resolvedSheetColorScheme)
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .presentationDetents(detents)
                    .presentationDragIndicator(.visible)
                    .modifier(
                        AppSheetBackgroundInteractionModifier(
                            enabled: allowBackgroundInteraction,
                            availableDetents: detents,
                            upThroughDetent: interactionDetent
                        )
                    )
                if context.horizontalSizeClassIsRegular {
                    sheetBody.presentationSizing(.form)
                } else {
                    sheetBody
                }
            }
            .popover(
                isPresented: popoverIsPresented,
                attachmentAnchor: .rect(.rect(CGRect(x: anchorX, y: anchorY, width: 1, height: 1))),
                arrowEdge: .top
            ) {
                sheetContent()
                    .softTopScrollEdgeContainer()
                    .appSynchronizedSheetAppearance(colorScheme: resolvedSheetColorScheme)
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .environment(\.usesSplitCommentsTopBarChrome, true)
                    .frame(width: context.popoverWidth, height: popoverHeight)
                    .presentationCompactAdaptation(.none)
            }

        if handlesInspector {
            let isInspectorOverlayPresented = context.wideMode == .inspector && isPresented
            let panelWidth = min(max(context.inspectorWidth, 340), 440)
            base.overlay {
                if isInspectorOverlayPresented {
                    ZStack(alignment: .trailing) {
                        Color.black.opacity(0.28)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture {
                                isPresented = false
                            }
                            .accessibilityLabel("关闭面板")
                            .accessibilityAddTraits(.isButton)
                        sheetContent()
                            .softTopScrollEdgeContainer()
                            .environment(\.colorScheme, resolvedSheetColorScheme)
                            .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                            .environment(\.usesSplitCommentsTopBarChrome, true)
                            .environment(\.videoDetailSplitSheetDismiss, .init {
                                isPresented = false
                            })
                            .frame(width: panelWidth)
                            .frame(maxHeight: .infinity)
                            .background(Color(.systemGroupedBackground))
                            .clipShape(
                                UnevenRoundedRectangle(
                                    topLeadingRadius: 20,
                                    bottomLeadingRadius: 20,
                                    bottomTrailingRadius: 0,
                                    topTrailingRadius: 0,
                                    style: .continuous
                                )
                            )
                            .shadow(color: .black.opacity(0.24), radius: 16, x: -4, y: 0)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                    .animation(.snappy(duration: 0.26, extraBounce: 0), value: isInspectorOverlayPresented)
                }
            }
        } else {
            base
        }
    }
}

private struct AppAdaptiveVideoSheetItemModifier<Item: Identifiable, SheetContent: View>: ViewModifier {
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Binding var item: Item?
    let context: AppVideoSheetContext
    let kind: AppSheetPresentationKind
    let allowBackgroundInteraction: Bool
    let handlesInspector: Bool
    let shortContentFraction: CGFloat
    let customDetents: Set<PresentationDetent>?
    let sheetContent: (Item) -> SheetContent

    func body(content: Content) -> some View {
        let resolvedSheetColorScheme = AppSheetAppearancePolicy.resolvedColorScheme(
            appContentColorScheme: appContentColorScheme,
            inheritedColorScheme: inheritedColorScheme
        )
        let belowHeight = context.belowVideoDetentHeight
        let portraitMaxFraction = context.portraitVideoSheetMaxFraction
        let detents = customDetents ?? AppSheetSizingPolicy.resolveDetents(
            kind: kind,
            belowVideoHeight: belowHeight,
            shortContentFraction: shortContentFraction,
            maxFraction: portraitMaxFraction
        )
        let interactionDetent: PresentationDetent? =
            belowHeight.map { .height($0) }
            ?? portraitMaxFraction.flatMap { fraction in
                let maxDetent = PresentationDetent.fraction(fraction)
                return detents.contains(maxDetent) ? maxDetent : .medium
            }

        let sheetItem = Binding<Item?>(
            get: { context.wideMode == .sheet ? item : nil },
            set: { newValue in if newValue == nil { item = nil } }
        )
        let popoverItem = Binding<Item?>(
            get: { context.wideMode == .popover ? item : nil },
            set: { newValue in if newValue == nil { item = nil } }
        )
        let anchorX = max(context.playerCenterX, 1)
        let anchorY = max(context.playerBottomY, 1)
        let popoverHeight = AppSheetSizingPolicy.widePopoverHeight(
            kind: kind,
            containerHeight: context.containerHeight,
            playerBottomY: context.playerBottomY,
            bottomSafeAreaInset: context.bottomSafeAreaInset
        )

        let base = content
            .sheet(item: sheetItem) { current in
                let sheetBody = sheetContent(current)
                    .softTopScrollEdgeContainer()
                    .appSynchronizedSheetAppearance(colorScheme: resolvedSheetColorScheme)
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .presentationDetents(detents)
                    .presentationDragIndicator(.visible)
                    .modifier(
                        AppSheetBackgroundInteractionModifier(
                            enabled: allowBackgroundInteraction,
                            availableDetents: detents,
                            upThroughDetent: interactionDetent
                        )
                    )
                if context.horizontalSizeClassIsRegular {
                    sheetBody.presentationSizing(.form)
                } else {
                    sheetBody
                }
            }
            .popover(
                item: popoverItem,
                attachmentAnchor: .rect(.rect(CGRect(x: anchorX, y: anchorY, width: 1, height: 1))),
                arrowEdge: .top
            ) { current in
                sheetContent(current)
                    .softTopScrollEdgeContainer()
                    .appSynchronizedSheetAppearance(colorScheme: resolvedSheetColorScheme)
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .environment(\.usesSplitCommentsTopBarChrome, true)
                    .frame(width: context.popoverWidth, height: popoverHeight)
                    .presentationCompactAdaptation(.none)
            }

        if handlesInspector {
            let isInspectorOverlayPresented = context.wideMode == .inspector && item != nil
            let panelWidth = min(max(context.inspectorWidth, 340), 440)
            base.overlay {
                if isInspectorOverlayPresented, let current = item {
                    ZStack(alignment: .trailing) {
                        Color.black.opacity(0.28)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture {
                                item = nil
                            }
                            .accessibilityLabel("关闭面板")
                            .accessibilityAddTraits(.isButton)
                        sheetContent(current)
                            .softTopScrollEdgeContainer()
                            .environment(\.colorScheme, resolvedSheetColorScheme)
                            .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                            .environment(\.usesSplitCommentsTopBarChrome, true)
                            .environment(\.videoDetailSplitSheetDismiss, .init {
                                item = nil
                            })
                            .frame(width: panelWidth)
                            .frame(maxHeight: .infinity)
                            .background(Color(.systemGroupedBackground))
                            .clipShape(
                                UnevenRoundedRectangle(
                                    topLeadingRadius: 20,
                                    bottomLeadingRadius: 20,
                                    bottomTrailingRadius: 0,
                                    topTrailingRadius: 0,
                                    style: .continuous
                                )
                            )
                            .shadow(color: .black.opacity(0.24), radius: 16, x: -4, y: 0)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                    .animation(.snappy(duration: 0.26, extraBounce: 0), value: isInspectorOverlayPresented)
                }
            }
        } else {
            base
        }
    }
}

private struct AppFullWidthVideoSheetPresentedModifier<SheetContent: View>: ViewModifier {
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Binding var isPresented: Bool
    let context: AppVideoSheetContext
    let kind: AppSheetPresentationKind
    let allowBackgroundInteraction: Bool
    let shortContentFraction: CGFloat
    let customDetents: Set<PresentationDetent>?
    let selectedDetent: Binding<PresentationDetent>?
    let overrideColorScheme: ColorScheme?
    let dragIndicatorVisibility: Visibility
    let prefersSystemPageSizingOnIPad: Bool
    let anchorsToSplitCommentsColumn: Bool
    let anchorsToSplitPlayerColumn: Bool
    let splitSelectionItemCount: Int?
    weak var splitCommentsAnchorView: UIView?
    let sheetContent: () -> SheetContent

    func body(content: Content) -> some View {
        let resolvedSheetColorScheme = overrideColorScheme ?? AppSheetAppearancePolicy.resolvedColorScheme(
            appContentColorScheme: appContentColorScheme,
            inheritedColorScheme: inheritedColorScheme
        )
        let usesSplitCommentsSheet =
            anchorsToSplitCommentsColumn && context.adaptiveMode == .twoColumnSplit && !context.usesFullscreenLayout
        let usesSplitPlayerSheet =
            !usesSplitCommentsSheet
            && anchorsToSplitPlayerColumn
            && context.adaptiveMode == .twoColumnSplit
            && !context.usesFullscreenLayout
        let belowHeight = context.belowVideoDetentHeight
        let stackedBelowSpec: AppStackedBelowVideoSheetSpec? =
            (!usesSplitCommentsSheet && !usesSplitPlayerSheet && customDetents == nil && selectedDetent == nil)
            ? belowHeight.map {
                AppSheetSizingPolicy.stackedBelowVideoSheetSpec(
                    kind: kind,
                    belowVideoHeight: $0,
                    selectionItemCount: splitSelectionItemCount,
                    requiresDualDetentForEdgeAttachment: context.requiresDualDetentForBelowVideoEdgeAttachment
                )
            } : nil
        let portraitMaxFraction =
            (!usesSplitCommentsSheet && !usesSplitPlayerSheet)
            ? context.portraitVideoSheetMaxFraction : nil
        let detents: Set<PresentationDetent> =
            if usesSplitCommentsSheet {
                [.large]
            } else {
                customDetents ?? AppSheetSizingPolicy.resolveDetents(
                    kind: kind,
                    belowVideoHeight: belowHeight,
                    shortContentFraction: shortContentFraction,
                    maxFraction: portraitMaxFraction
                )
            }
        let interactionDetent: PresentationDetent? =
            if usesSplitCommentsSheet {
                .large
            } else {
                belowHeight.map { .height($0) }
                    ?? portraitMaxFraction.flatMap { fraction in
                        let maxDetent = PresentationDetent.fraction(fraction)
                        return detents.contains(maxDetent) ? maxDetent : .medium
                    }
            }
        let splitSheetWidth = max((context.resolvedSplitCommentsWidth - 12).rounded(), 300)
        let splitSheetHeight: CGFloat? = context.containerHeight > 200
            ? (context.containerHeight - 16).rounded() : nil

        content
            .sheet(isPresented: $isPresented) {
                let baseSheet = sheetContent()
                    .softTopScrollEdgeContainer()
                    .appSynchronizedSheetAppearance(colorScheme: resolvedSheetColorScheme)
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .environment(\.videoDetailSplitColumnOverlay, nil)
                    .environment(\.videoDetailSplitSheetDismiss, nil)
                if usesSplitPlayerSheet {
                    baseSheet.modifier(
                        AppSplitPlayerSheetPresentationModifier(
                            context: context,
                            kind: kind,
                            selectionItemCount: splitSelectionItemCount
                        )
                    )
                } else if let stackedBelowSpec {
                    baseSheet.modifier(
                        AppStackedBelowVideoSheetPresentationModifier(
                            spec: stackedBelowSpec,
                            allowBackgroundInteraction: allowBackgroundInteraction,
                            fallbackWidth: context.containerWidth > 0 ? context.containerWidth : nil,
                            usesCompactTopBarChrome: context.isDuoDisplay
                        )
                    )
                } else {
                    let detentedBase: AnyView = if let selectedDetent {
                        AnyView(baseSheet.presentationDetents(detents, selection: selectedDetent))
                    } else {
                        AnyView(baseSheet.presentationDetents(detents))
                    }
                    let configured = detentedBase
                        .modifier(AppSheetScrollInteractionModifier(prefersScrolls: portraitMaxFraction != nil))
                        .presentationDragIndicator(dragIndicatorVisibility)
                        .modifier(
                            AppSheetBackgroundInteractionModifier(
                                enabled: allowBackgroundInteraction || usesSplitCommentsSheet,
                                availableDetents: detents,
                                upThroughDetent: interactionDetent
                            )
                        )
                    if usesSplitCommentsSheet {
                        configured.modifier(
                            AppSplitCommentsSheetPresentationModifier(
                                columnWidth: context.resolvedSplitCommentsWidth,
                                targetWidth: splitSheetWidth,
                                targetHeight: splitSheetHeight,
                                anchorView: splitCommentsAnchorView
                            )
                        )
                    } else if prefersSystemPageSizingOnIPad
                        && !context.isDuoDisplay
                        && UIDevice.current.userInterfaceIdiom == .pad
                    {
                        configured
                            .presentationSizing(.page)
                    } else {
                        configured
                            .environment(\.usesSplitCommentsTopBarChrome, context.isDuoDisplay)
                            .appFullWidthSheetPresentation(
                                fallbackWidth: context.containerWidth > 0 ? context.containerWidth : nil
                            )
                    }
                }
            }
    }
}

private struct AppFullWidthVideoSheetItemModifier<Item: Identifiable, SheetContent: View>: ViewModifier {
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Binding var item: Item?
    let context: AppVideoSheetContext
    let kind: AppSheetPresentationKind
    let allowBackgroundInteraction: Bool
    let shortContentFraction: CGFloat
    let customDetents: Set<PresentationDetent>?
    let anchorsToSplitCommentsColumn: Bool
    let anchorsToSplitPlayerColumn: Bool
    let splitSelectionItemCount: ((Item) -> Int)?
    weak var splitCommentsAnchorView: UIView?
    let sheetContent: (Item) -> SheetContent

    func body(content: Content) -> some View {
        let resolvedSheetColorScheme = AppSheetAppearancePolicy.resolvedColorScheme(
            appContentColorScheme: appContentColorScheme,
            inheritedColorScheme: inheritedColorScheme
        )
        let usesSplitCommentsSheet =
            anchorsToSplitCommentsColumn && context.adaptiveMode == .twoColumnSplit && !context.usesFullscreenLayout
        let usesSplitPlayerSheet =
            !usesSplitCommentsSheet
            && anchorsToSplitPlayerColumn
            && context.adaptiveMode == .twoColumnSplit
            && !context.usesFullscreenLayout
        let belowHeight = context.belowVideoDetentHeight
        let portraitMaxFraction =
            (!usesSplitCommentsSheet && !usesSplitPlayerSheet)
            ? context.portraitVideoSheetMaxFraction : nil
        let detents: Set<PresentationDetent> =
            if usesSplitCommentsSheet {
                [.large]
            } else {
                customDetents ?? AppSheetSizingPolicy.resolveDetents(
                    kind: kind,
                    belowVideoHeight: belowHeight,
                    shortContentFraction: shortContentFraction,
                    maxFraction: portraitMaxFraction
                )
            }
        let interactionDetent: PresentationDetent? =
            if usesSplitCommentsSheet {
                .large
            } else {
                belowHeight.map { .height($0) }
                    ?? portraitMaxFraction.flatMap { fraction in
                        let maxDetent = PresentationDetent.fraction(fraction)
                        return detents.contains(maxDetent) ? maxDetent : .medium
                    }
            }
        let splitSheetWidth = max((context.resolvedSplitCommentsWidth - 12).rounded(), 300)
        let splitSheetHeight: CGFloat? = context.containerHeight > 200
            ? (context.containerHeight - 16).rounded() : nil

        content
            .sheet(item: $item) { current in
                let rawSheet = sheetContent(current)
                    .softTopScrollEdgeContainer()
                    .appSynchronizedSheetAppearance(colorScheme: resolvedSheetColorScheme)
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .environment(\.videoDetailSplitColumnOverlay, nil)
                    .environment(\.videoDetailSplitSheetDismiss, nil)
                if usesSplitPlayerSheet {
                    rawSheet.modifier(
                        AppSplitPlayerSheetPresentationModifier(
                            context: context,
                            kind: kind,
                            selectionItemCount: splitSelectionItemCount?(current)
                        )
                    )
                } else if !usesSplitCommentsSheet, customDetents == nil, let belowHeight {
                    let stackedBelowSpec = AppSheetSizingPolicy.stackedBelowVideoSheetSpec(
                        kind: kind,
                        belowVideoHeight: belowHeight,
                        selectionItemCount: splitSelectionItemCount?(current),
                        requiresDualDetentForEdgeAttachment: context.requiresDualDetentForBelowVideoEdgeAttachment
                    )
                    rawSheet.modifier(
                        AppStackedBelowVideoSheetPresentationModifier(
                            spec: stackedBelowSpec,
                            allowBackgroundInteraction: allowBackgroundInteraction,
                            fallbackWidth: context.containerWidth > 0 ? context.containerWidth : nil,
                            usesCompactTopBarChrome: context.isDuoDisplay
                        )
                    )
                } else {
                    let baseSheet = rawSheet
                        .presentationDetents(detents)
                        .modifier(AppSheetScrollInteractionModifier(prefersScrolls: portraitMaxFraction != nil))
                        .presentationDragIndicator(.visible)
                        .modifier(
                            AppSheetBackgroundInteractionModifier(
                                enabled: allowBackgroundInteraction || usesSplitCommentsSheet,
                                availableDetents: detents,
                                upThroughDetent: interactionDetent
                            )
                        )
                    if usesSplitCommentsSheet {
                        baseSheet.modifier(
                            AppSplitCommentsSheetPresentationModifier(
                                columnWidth: context.resolvedSplitCommentsWidth,
                                targetWidth: splitSheetWidth,
                                targetHeight: splitSheetHeight,
                                anchorView: splitCommentsAnchorView
                            )
                        )
                    } else {
                        baseSheet
                            .environment(\.usesSplitCommentsTopBarChrome, context.isDuoDisplay)
                            .appFullWidthSheetPresentation(
                                fallbackWidth: context.containerWidth > 0 ? context.containerWidth : nil
                            )
                    }
                }
            }
    }
}

private struct AppFullWidthCommentSheetItemModifier<Item: Identifiable, SheetContent: View>: ViewModifier {
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Binding var item: Item?
    let sheetContent: (Item) -> SheetContent

    func body(content: Content) -> some View {
        let resolvedSheetColorScheme = AppSheetAppearancePolicy.resolvedColorScheme(
            appContentColorScheme: appContentColorScheme,
            inheritedColorScheme: inheritedColorScheme
        )
        content
            .sheet(item: $item) { current in
                sheetContent(current)
                    .appSynchronizedSheetAppearance(colorScheme: resolvedSheetColorScheme)
                    .environment(\.videoDetailSplitColumnOverlay, nil)
                    .environment(\.videoDetailSplitSheetDismiss, nil)
                    .appFullWidthSheetPresentation()
            }
    }
}

private struct AppSheetScrollInteractionModifier: ViewModifier {
    let prefersScrolls: Bool

    func body(content: Content) -> some View {
        if prefersScrolls {
            content.presentationContentInteraction(.scrolls)
        } else {
            content
        }
    }
}

struct AppSheetBackgroundInteractionModifier: ViewModifier {
    let enabled: Bool
    let availableDetents: Set<PresentationDetent>
    let upThroughDetent: PresentationDetent?

    func body(content: Content) -> some View {
        let targetDetent = upThroughDetent ?? .medium
        if enabled, availableDetents.contains(targetDetent) {
            content.presentationBackgroundInteraction(.enabled(upThrough: targetDetent))
        } else {
            content
        }
    }
}

extension View {
    func appNativeSheetRootChrome(
        title: String,
        closeAccessibilityIdentifier: String = "",
        onClose: @escaping () -> Void
    ) -> some View {
        modifier(
            AppNativeSheetRootCloseOnlyChromeModifier(
                title: title,
                closeAccessibilityIdentifier: closeAccessibilityIdentifier,
                onClose: onClose
            )
        )
    }

    func appNativeSheetRootChrome<TrailingContent: View>(
        title: String,
        closeAccessibilityIdentifier: String = "",
        onClose: @escaping () -> Void,
        @ViewBuilder trailing: () -> TrailingContent
    ) -> some View {
        modifier(
            AppNativeSheetRootChromeModifier(
                title: title,
                closeAccessibilityIdentifier: closeAccessibilityIdentifier,
                onClose: onClose,
                trailingContent: trailing()
            )
        )
    }

    func appNativeSheetSubpageChrome(
        title: String,
        backAccessibilityIdentifier: String = "",
        onBack: @escaping () -> Void
    ) -> some View {
        modifier(
            AppNativeSheetSubpageBackOnlyChromeModifier(
                title: title,
                backAccessibilityIdentifier: backAccessibilityIdentifier,
                onBack: onBack
            )
        )
    }

    func appNativeSheetSubpageChrome<TrailingContent: View>(
        title: String,
        backAccessibilityIdentifier: String = "",
        onBack: @escaping () -> Void,
        @ViewBuilder trailing: () -> TrailingContent
    ) -> some View {
        modifier(
            AppNativeSheetSubpageChromeModifier(
                title: title,
                backAccessibilityIdentifier: backAccessibilityIdentifier,
                onBack: onBack,
                trailingContent: trailing()
            )
        )
    }

    func appSynchronizedSheetAppearance(colorScheme: ColorScheme? = nil) -> some View {
        modifier(AppSynchronizedSheetAppearanceModifier(explicitColorScheme: colorScheme))
    }

    func appNativeNonVideoSheetSizing(
        kind: AppSheetPresentationKind = .mediumOrLarge,
        wideSizing: AppNonVideoWideSizing = .form,
        shortContentFraction: CGFloat = 0.42
    ) -> some View {
        modifier(
            AppNativeNonVideoSheetSizingModifier(
                kind: kind,
                wideSizing: wideSizing,
                shortContentFraction: shortContentFraction
            )
        )
    }

    func appFullWidthSheetPresentation(
        fallbackWidth: CGFloat? = nil,
        maxAllowedHeight: CGFloat? = nil
    ) -> some View {
        modifier(
            AppFullWidthSheetPresentationModifier(
                fallbackWidth: fallbackWidth,
                maxAllowedHeight: maxAllowedHeight
            )
        )
    }

    func appFullWidthVideoSheet<SheetContent: View>(
        isPresented: Binding<Bool>,
        context: AppVideoSheetContext,
        kind: AppSheetPresentationKind = .mediumOrLarge,
        allowBackgroundInteraction: Bool = true,
        shortContentFraction: CGFloat = 0.42,
        customDetents: Set<PresentationDetent>? = nil,
        selectedDetent: Binding<PresentationDetent>? = nil,
        overrideColorScheme: ColorScheme? = nil,
        dragIndicatorVisibility: Visibility = .visible,
        prefersSystemPageSizingOnIPad: Bool = false,
        anchorsToSplitCommentsColumn: Bool = false,
        anchorsToSplitPlayerColumn: Bool = false,
        splitSelectionItemCount: Int? = nil,
        splitCommentsAnchorView: UIView? = nil,
        @ViewBuilder content: @escaping () -> SheetContent
    ) -> some View {
        modifier(
            AppFullWidthVideoSheetPresentedModifier(
                isPresented: isPresented,
                context: context,
                kind: kind,
                allowBackgroundInteraction: allowBackgroundInteraction,
                shortContentFraction: shortContentFraction,
                customDetents: customDetents,
                selectedDetent: selectedDetent,
                overrideColorScheme: overrideColorScheme,
                dragIndicatorVisibility: dragIndicatorVisibility,
                prefersSystemPageSizingOnIPad: prefersSystemPageSizingOnIPad,
                anchorsToSplitCommentsColumn: anchorsToSplitCommentsColumn,
                anchorsToSplitPlayerColumn: anchorsToSplitPlayerColumn,
                splitSelectionItemCount: splitSelectionItemCount,
                splitCommentsAnchorView: splitCommentsAnchorView,
                sheetContent: content
            )
        )
    }

    func appFullWidthVideoSheet<Item: Identifiable, SheetContent: View>(
        item: Binding<Item?>,
        context: AppVideoSheetContext,
        kind: AppSheetPresentationKind = .mediumOrLarge,
        allowBackgroundInteraction: Bool = true,
        shortContentFraction: CGFloat = 0.42,
        customDetents: Set<PresentationDetent>? = nil,
        anchorsToSplitCommentsColumn: Bool = false,
        anchorsToSplitPlayerColumn: Bool = false,
        splitSelectionItemCount: ((Item) -> Int)? = nil,
        splitCommentsAnchorView: UIView? = nil,
        @ViewBuilder content: @escaping (Item) -> SheetContent
    ) -> some View {
        modifier(
            AppFullWidthVideoSheetItemModifier(
                item: item,
                context: context,
                kind: kind,
                allowBackgroundInteraction: allowBackgroundInteraction,
                shortContentFraction: shortContentFraction,
                customDetents: customDetents,
                anchorsToSplitCommentsColumn: anchorsToSplitCommentsColumn,
                anchorsToSplitPlayerColumn: anchorsToSplitPlayerColumn,
                splitSelectionItemCount: splitSelectionItemCount,
                splitCommentsAnchorView: splitCommentsAnchorView,
                sheetContent: content
            )
        )
    }

    func appFullWidthCommentSheet<Item: Identifiable, SheetContent: View>(
        item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item) -> SheetContent
    ) -> some View {
        modifier(AppFullWidthCommentSheetItemModifier(item: item, sheetContent: content))
    }

    func appAdaptiveVideoSheet<SheetContent: View>(
        isPresented: Binding<Bool>,
        context: AppVideoSheetContext,
        kind: AppSheetPresentationKind = .mediumOrLarge,
        allowBackgroundInteraction: Bool = true,
        handlesInspector: Bool = true,
        shortContentFraction: CGFloat = 0.42,
        customDetents: Set<PresentationDetent>? = nil,
        @ViewBuilder content: @escaping () -> SheetContent
    ) -> some View {
        modifier(
            AppAdaptiveVideoSheetPresentedModifier(
                isPresented: isPresented,
                context: context,
                kind: kind,
                allowBackgroundInteraction: allowBackgroundInteraction,
                handlesInspector: handlesInspector,
                shortContentFraction: shortContentFraction,
                customDetents: customDetents,
                sheetContent: content
            )
        )
    }

    func appAdaptiveVideoSheet<Item: Identifiable, SheetContent: View>(
        item: Binding<Item?>,
        context: AppVideoSheetContext,
        kind: AppSheetPresentationKind = .mediumOrLarge,
        allowBackgroundInteraction: Bool = true,
        handlesInspector: Bool = true,
        shortContentFraction: CGFloat = 0.42,
        customDetents: Set<PresentationDetent>? = nil,
        @ViewBuilder content: @escaping (Item) -> SheetContent
    ) -> some View {
        modifier(
            AppAdaptiveVideoSheetItemModifier(
                item: item,
                context: context,
                kind: kind,
                allowBackgroundInteraction: allowBackgroundInteraction,
                handlesInspector: handlesInspector,
                shortContentFraction: shortContentFraction,
                customDetents: customDetents,
                sheetContent: content
            )
        )
    }
}
