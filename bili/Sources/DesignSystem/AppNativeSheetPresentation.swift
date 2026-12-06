import SwiftUI
import UIKit

nonisolated enum AppSheetPresentationKind: Equatable, Sendable {
    case shortContent
    case mediumOrLarge
    case detailContent
}

nonisolated enum AppSheetWideMode: Equatable, Sendable {
    case sheet
    case popover
    case inspector
}

nonisolated enum AppNonVideoWideSizing: Equatable, Sendable {
    case form
    case page
}

nonisolated struct AppVideoSheetContext: Equatable, Sendable {
    let adaptiveMode: VideoDetailAdaptiveMode
    let horizontalSizeClassIsRegular: Bool
    let usesDuoFoldedHorizontalBounds: Bool
    let usesFullscreenLayout: Bool
    let containerWidth: CGFloat
    let containerHeight: CGFloat
    let playerBottomY: CGFloat
    let playerCenterX: CGFloat
    let videoAspectRatio: CGFloat

    static let defaultCompact = AppVideoSheetContext(
        adaptiveMode: .compactStacked,
        horizontalSizeClassIsRegular: false,
        usesDuoFoldedHorizontalBounds: false,
        usesFullscreenLayout: false,
        containerWidth: 393,
        containerHeight: 852,
        playerBottomY: 0,
        playerCenterX: 196.5,
        videoAspectRatio: 16.0 / 9.0
    )

    var isPortraitVideo: Bool {
        videoAspectRatio > 0 && videoAspectRatio < AppSheetSizingPolicy.portraitVideoAspectThreshold
    }

    var belowVideoDetentHeight: CGFloat? {
        guard !usesFullscreenLayout, adaptiveMode == .compactStacked else {
            return nil
        }
        return AppSheetSizingPolicy.belowVideoDetentHeight(
            containerHeight: containerHeight,
            playerBottomY: playerBottomY,
            videoAspectRatio: videoAspectRatio
        )
    }

    /// 竖屏视频以 bottom sheet 展示时的最大高度占比（不超过屏幕高度的 65%）。
    /// 横屏双栏 `.inspector` 模式不受此限制。
    var portraitVideoSheetMaxFraction: CGFloat? {
        guard isPortraitVideo, wideMode == .sheet else {
            return nil
        }
        return AppSheetSizingPolicy.portraitVideoSheetMaxFraction
    }

    var wideMode: AppSheetWideMode {
        AppSheetSizingPolicy.resolveVideoSheetPresentation(
            adaptiveMode: adaptiveMode,
            horizontalSizeClassIsRegular: horizontalSizeClassIsRegular,
            usesDuoFoldedHorizontalBounds: usesDuoFoldedHorizontalBounds,
            usesFullscreenLayout: usesFullscreenLayout,
            videoAspectRatio: videoAspectRatio
        )
    }

    var popoverWidth: CGFloat {
        AppSheetSizingPolicy.widePopoverWidth(containerWidth: containerWidth)
    }

    var inspectorWidth: CGFloat {
        AppSheetSizingPolicy.inspectorWidth(containerWidth: containerWidth)
    }
}

private struct AppVideoSheetContextEnvironmentKey: EnvironmentKey {
    static let defaultValue: AppVideoSheetContext = .defaultCompact
}

extension EnvironmentValues {
    var appVideoSheetContext: AppVideoSheetContext {
        get { self[AppVideoSheetContextEnvironmentKey.self] }
        set { self[AppVideoSheetContextEnvironmentKey.self] = newValue }
    }

    @Entry var appAdaptiveVideoSheetManagedDetents = false
}

nonisolated enum AppSheetSizingPolicy {
    static let portraitVideoAspectThreshold: CGFloat = 0.9
    static let portraitVideoSheetMaxFraction: CGFloat = 0.65
    static let minimumBelowVideoSheetHeight: CGFloat = 180
    static let minimumRemainingHeightAboveSheet: CGFloat = 200
    static let belowVideoGap: CGFloat = 26

    /// 计算不遮挡视频画面的最大弹窗高度。
    /// - Note: 当 `videoAspectRatio < 0.9`（竖屏视频）时返回 `nil`，豁免「不覆盖视频区域」限制，
    ///   改由 `portraitVideoSheetMaxFraction` 限制最高不超过屏幕高度的 65%。
    ///   同时不再重复减去 `bottomSafeAreaInset`，因为 SwiftUI `.presentationDetents([.height(...)])` 的测量已贴合屏幕底边。
    static func belowVideoDetentHeight(
        containerHeight: CGFloat,
        playerBottomY: CGFloat,
        videoAspectRatio: CGFloat? = nil
    ) -> CGFloat? {
        if let videoAspectRatio, videoAspectRatio > 0, videoAspectRatio < portraitVideoAspectThreshold {
            return nil
        }
        guard containerHeight.isFinite,
              playerBottomY.isFinite,
              containerHeight > 0,
              playerBottomY > 0
        else {
            return nil
        }
        let availableHeight = containerHeight - playerBottomY - belowVideoGap
        guard availableHeight >= minimumBelowVideoSheetHeight else {
            return nil
        }
        let maxAllowedHeight = max(containerHeight - minimumRemainingHeightAboveSheet, minimumBelowVideoSheetHeight)
        return min(availableHeight, maxAllowedHeight).rounded(.down)
    }

    static func resolveVideoSheetPresentation(
        adaptiveMode: VideoDetailAdaptiveMode,
        horizontalSizeClassIsRegular: Bool,
        usesDuoFoldedHorizontalBounds: Bool,
        usesFullscreenLayout: Bool,
        videoAspectRatio: CGFloat
    ) -> AppSheetWideMode {
        if adaptiveMode == .twoColumnSplit && !usesFullscreenLayout {
            return .inspector
        }
        let isPortraitVideo = videoAspectRatio > 0 && videoAspectRatio < portraitVideoAspectThreshold
        if !isPortraitVideo,
           !usesFullscreenLayout,
           adaptiveMode == .compactStacked,
           (horizontalSizeClassIsRegular || usesDuoFoldedHorizontalBounds)
        {
            return .popover
        }
        return .sheet
    }

    static func widePopoverWidth(containerWidth: CGFloat) -> CGFloat {
        guard containerWidth.isFinite, containerWidth > 0 else {
            return 420
        }
        let proposed = (containerWidth * 0.56).rounded(.down)
        return min(max(proposed, 380), 480)
    }

    static func widePopoverMaxHeight(containerHeight: CGFloat, playerBottomY: CGFloat) -> CGFloat {
        guard containerHeight.isFinite, containerHeight > 0 else {
            return 520
        }
        let below = max(containerHeight - max(playerBottomY, 0) - 24, 280)
        return min(below, 640)
    }

    static func inspectorWidth(containerWidth: CGFloat) -> CGFloat {
        guard containerWidth.isFinite, containerWidth > 0 else {
            return 380
        }
        return min(max((containerWidth * 0.34).rounded(.down), 340), 440)
    }

    @MainActor static func usesFullWidthBottomSheetCover(
        horizontalSizeClass: UserInterfaceSizeClass?,
        isDuoDisplayHint: Bool = false,
        context: AppVideoSheetContext? = nil
    ) -> Bool {
        if UIDevice.current.userInterfaceIdiom == .pad {
            return true
        }
        if horizontalSizeClass == .regular || isDuoDisplayHint {
            return true
        }
        if let context {
            if context.horizontalSizeClassIsRegular || context.usesDuoFoldedHorizontalBounds {
                return true
            }
            let contextSize = CGSize(width: context.containerWidth, height: context.containerHeight)
            if AdaptiveLayoutPolicy.isDuoDisplay(
                containerSize: contextSize,
                userInterfaceIdiom: UIDevice.current.userInterfaceIdiom
            ) {
                return true
            }
        }
        if let window = UIApplication.shared.playbackDetailForegroundKeyWindow {
            let idiom = window.traitCollection.userInterfaceIdiom
            if idiom == .pad || window.traitCollection.horizontalSizeClass == .regular {
                return true
            }
            if AdaptiveLayoutPolicy.isDuoDisplay(containerSize: window.bounds.size, userInterfaceIdiom: idiom) {
                return true
            }
        }
        return false
    }

    static func resolveDetents(
        kind: AppSheetPresentationKind,
        belowVideoHeight: CGFloat?,
        shortContentFraction: CGFloat = 0.42,
        maxFraction: CGFloat? = nil
    ) -> Set<PresentationDetent> {
        if let belowVideoHeight {
            switch kind {
            case .shortContent:
                let shortHeight = max(
                    min(belowVideoHeight, (belowVideoHeight * 0.72).rounded(.down)),
                    minimumBelowVideoSheetHeight
                )
                if belowVideoHeight - shortHeight >= 60 {
                    return [.height(shortHeight), .height(belowVideoHeight)]
                }
                return [.height(belowVideoHeight)]
            case .mediumOrLarge, .detailContent:
                return [.height(belowVideoHeight)]
            }
        }

        if let maxFraction, maxFraction.isFinite, maxFraction > 0, maxFraction < 1 {
            switch kind {
            case .shortContent:
                let clampedShort = min(shortContentFraction, maxFraction)
                if maxFraction >= 0.50 {
                    if clampedShort < 0.50 {
                        return [.fraction(clampedShort), .medium]
                    }
                    return [.fraction(clampedShort)]
                }
                if maxFraction - clampedShort >= 0.08 {
                    return [.fraction(clampedShort), .fraction(maxFraction)]
                }
                return [.fraction(maxFraction)]
            case .mediumOrLarge, .detailContent:
                return [.fraction(maxFraction)]
            }
        }

        switch kind {
        case .shortContent:
            return [.fraction(shortContentFraction), .medium]
        case .mediumOrLarge:
            return [.medium, .large]
        case .detailContent:
            return [.large]
        }
    }
}

struct AppSheetCloseButton: View {
    let action: () -> Void
    var accessibilityLabel: String = "关闭"
    var accessibilityIdentifier: String = ""

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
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
            Image(systemName: "chevron.backward")
        }
        .tint(.primary)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

private struct AppNativeSheetRootChromeModifier<TrailingContent: View>: ViewModifier {
    let title: String
    let closeAccessibilityIdentifier: String
    let onClose: () -> Void
    let trailingContent: TrailingContent

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .softTopScrollEdgeContainer()
            .nativeBottomScrollEdgeBlur()
            .toolbar {
                ToolbarItem(placement: .bottomBar) {
                    AppSheetCloseButton(
                        action: onClose,
                        accessibilityIdentifier: closeAccessibilityIdentifier
                    )
                }
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    trailingContent
                        .tint(.primary)
                }
            }
    }
}

private struct AppNativeSheetRootCloseOnlyChromeModifier: ViewModifier {
    let title: String
    let closeAccessibilityIdentifier: String
    let onClose: () -> Void

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .softTopScrollEdgeContainer()
            .nativeBottomScrollEdgeBlur()
            .toolbar {
                ToolbarItem(placement: .bottomBar) {
                    AppSheetCloseButton(
                        action: onClose,
                        accessibilityIdentifier: closeAccessibilityIdentifier
                    )
                }
                ToolbarSpacer(.flexible, placement: .bottomBar)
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
            .nativeBottomScrollEdgeBlur()
            .toolbar {
                ToolbarItem(placement: .bottomBar) {
                    AppSheetBackButton(
                        action: onBack,
                        accessibilityIdentifier: backAccessibilityIdentifier
                    )
                }
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    trailingContent
                        .tint(.primary)
                }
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
            .nativeBottomScrollEdgeBlur()
            .toolbar {
                ToolbarItem(placement: .bottomBar) {
                    AppSheetBackButton(
                        action: onBack,
                        accessibilityIdentifier: backAccessibilityIdentifier
                    )
                }
                ToolbarSpacer(.flexible, placement: .bottomBar)
            }
    }
}

private struct AppNativeNonVideoSheetSizingModifier: ViewModifier {
    @Environment(\.appVideoSheetContext) private var videoSheetContext
    @Environment(\.videoDetailSplitColumnOverlay) private var splitColumnOverlay
    let kind: AppSheetPresentationKind
    let wideSizing: AppNonVideoWideSizing
    let shortContentFraction: CGFloat

    func body(content: Content) -> some View {
        let activeContext = splitColumnOverlay?.videoSheetContext ?? videoSheetContext
        let detents = AppSheetSizingPolicy.resolveDetents(
            kind: kind,
            belowVideoHeight: nil,
            shortContentFraction: shortContentFraction,
            maxFraction: activeContext.portraitVideoSheetMaxFraction
        )
        let styled = content
            .softTopScrollEdgeContainer()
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
    @Binding var isPresented: Bool
    let context: AppVideoSheetContext
    let kind: AppSheetPresentationKind
    let allowBackgroundInteraction: Bool
    let handlesInspector: Bool
    let shortContentFraction: CGFloat
    let customDetents: Set<PresentationDetent>?
    let sheetContent: () -> SheetContent

    func body(content: Content) -> some View {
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
        let maxPopoverHeight = AppSheetSizingPolicy.widePopoverMaxHeight(
            containerHeight: context.containerHeight,
            playerBottomY: context.playerBottomY
        )

        let base = content
            .sheet(isPresented: sheetIsPresented) {
                let sheetBody = sheetContent()
                    .softTopScrollEdgeContainer()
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
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .frame(width: context.popoverWidth)
                    .frame(maxHeight: maxPopoverHeight)
                    .presentationCompactAdaptation(.none)
            }

        if handlesInspector {
            let inspectorIsPresented = Binding<Bool>(
                get: { context.wideMode == .inspector && isPresented },
                set: { newValue in if !newValue { isPresented = false } }
            )
            base.inspector(isPresented: inspectorIsPresented) {
                sheetContent()
                    .softTopScrollEdgeContainer()
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .inspectorColumnWidth(min: 340, ideal: context.inspectorWidth, max: 440)
            }
        } else {
            base
        }
    }
}

private struct AppAdaptiveVideoSheetItemModifier<Item: Identifiable, SheetContent: View>: ViewModifier {
    @Binding var item: Item?
    let context: AppVideoSheetContext
    let kind: AppSheetPresentationKind
    let allowBackgroundInteraction: Bool
    let handlesInspector: Bool
    let shortContentFraction: CGFloat
    let customDetents: Set<PresentationDetent>?
    let sheetContent: (Item) -> SheetContent

    func body(content: Content) -> some View {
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
        let maxPopoverHeight = AppSheetSizingPolicy.widePopoverMaxHeight(
            containerHeight: context.containerHeight,
            playerBottomY: context.playerBottomY
        )

        let base = content
            .sheet(item: sheetItem) { current in
                let sheetBody = sheetContent(current)
                    .softTopScrollEdgeContainer()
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
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .frame(width: context.popoverWidth)
                    .frame(maxHeight: maxPopoverHeight)
                    .presentationCompactAdaptation(.none)
            }

        if handlesInspector {
            let inspectorIsPresented = Binding<Bool>(
                get: { context.wideMode == .inspector && item != nil },
                set: { newValue in if !newValue { item = nil } }
            )
            base.inspector(isPresented: inspectorIsPresented) {
                if let current = item {
                    sheetContent(current)
                        .softTopScrollEdgeContainer()
                        .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                        .inspectorColumnWidth(min: 340, ideal: context.inspectorWidth, max: 440)
                }
            }
        } else {
            base
        }
    }
}

struct AppFullWidthSheetPresentationSizing: PresentationSizing, Sendable {
    let fallbackWidth: CGFloat?

    init(fallbackWidth: CGFloat? = nil) {
        self.fallbackWidth = fallbackWidth
    }

    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        let resolvedWidth: CGFloat? = {
            if let fallbackWidth, fallbackWidth.isFinite, fallbackWidth > 0 {
                return fallbackWidth
            }
            if Thread.isMainThread {
                return MainActor.assumeIsolated {
                    UIApplication.shared.playbackDetailForegroundKeyWindow?.bounds.width
                }
            }
            return nil
        }()
        return ProposedViewSize(width: resolvedWidth, height: nil)
    }
}

private struct AppFullWidthSheetConfigurator: UIViewControllerRepresentable {
    func makeUIViewController(context _: Context) -> Controller { Controller() }
    func updateUIViewController(_ uiViewController: Controller, context _: Context) {
        uiViewController.applyFullWidthIfNeeded()
    }

    final class Controller: UIViewController {
        override func loadView() {
            let view = UIView(frame: .zero)
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            self.view = view
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            applyFullWidthIfNeeded()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            applyFullWidthIfNeeded()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            applyFullWidthIfNeeded()
        }

        override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            coordinator.animate(
                alongsideTransition: { [weak self] _ in self?.applyFullWidthIfNeeded() },
                completion: { [weak self] _ in self?.applyFullWidthIfNeeded() }
            )
        }

        func applyFullWidthIfNeeded() {
            guard let presentedVC = enclosingSheetPresentedController(),
                  let sheet = presentedVC.sheetPresentationController
            else {
                return
            }
            let window = presentedVC.view.window ?? view.window ?? UIApplication.shared.playbackDetailForegroundKeyWindow
            let containerWidth = sheet.containerView?.bounds.width
                ?? window?.bounds.width
                ?? presentedVC.presentingViewController?.view.bounds.width
                ?? 0
            guard containerWidth.isFinite, containerWidth > 0 else { return }

            let usesRegularWidthContainer =
                presentedVC.presentingViewController?.traitCollection.horizontalSizeClass == .regular
                || window?.traitCollection.horizontalSizeClass == .regular
                || UIDevice.current.userInterfaceIdiom == .pad
                || AdaptiveLayoutPolicy.isDuoDisplay(
                    containerSize: window?.bounds.size ?? CGSize(width: containerWidth, height: 0),
                    userInterfaceIdiom: window?.traitCollection.userInterfaceIdiom ?? UIDevice.current.userInterfaceIdiom
                )
            guard usesRegularWidthContainer else { return }

            if sheet.prefersPageSizing {
                sheet.prefersPageSizing = false
            }
            if !sheet.prefersEdgeAttachedInCompactHeight {
                sheet.prefersEdgeAttachedInCompactHeight = true
            }
            if sheet.widthFollowsPreferredContentSizeWhenEdgeAttached {
                sheet.widthFollowsPreferredContentSizeWhenEdgeAttached = false
            }
            if abs(presentedVC.preferredContentSize.width - containerWidth) > 0.5 {
                presentedVC.preferredContentSize = CGSize(
                    width: containerWidth,
                    height: presentedVC.preferredContentSize.height
                )
            }
        }

        private func enclosingSheetPresentedController() -> UIViewController? {
            var cursor: UIViewController? = self
            var candidate: UIViewController?
            while let current = cursor {
                if current.sheetPresentationController != nil {
                    candidate = current
                }
                if current.presentingViewController != nil, current.sheetPresentationController != nil {
                    return current
                }
                cursor = current.parent
            }
            return candidate
        }
    }
}

private struct AppFullWidthBottomSheetShell<SheetContent: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let belowVideoHeight: CGFloat?
    let portraitVideoMaxFraction: CGFloat?
    let prefersLargeInitialHeight: Bool
    let isVideoAnchored: Bool
    let onDismiss: () -> Void
    @ViewBuilder let sheetContent: () -> SheetContent

    @State private var isExpandedToLarge = false
    @State private var dragTranslationY: CGFloat = 0
    @State private var isBackdropVisible = false
    @State private var containerSafeAreaInsets = EdgeInsets()

    private var canExpandToLarge: Bool {
        belowVideoHeight == nil && portraitVideoMaxFraction == nil && !prefersLargeInitialHeight
    }

    private func mediumHeight(for containerHeight: CGFloat) -> CGFloat {
        if let belowVideoHeight, belowVideoHeight.isFinite, belowVideoHeight > 0 {
            return max(min(belowVideoHeight, max(containerHeight - 24, 1)), 1)
        }
        if let portraitVideoMaxFraction, portraitVideoMaxFraction.isFinite,
           portraitVideoMaxFraction > 0, portraitVideoMaxFraction < 1
        {
            return max((containerHeight * portraitVideoMaxFraction).rounded(.down), 1)
        }
        let minComfortable = min(containerHeight * 0.85, 440)
        return max((containerHeight * 0.65).rounded(.down), minComfortable, 1)
    }

    private func largeHeight(for containerHeight: CGFloat, topSafeArea: CGFloat) -> CGFloat {
        let topClearance = max(topSafeArea, 16) + 12
        return max(containerHeight - topClearance, mediumHeight(for: containerHeight))
    }

    private func targetHeight(for containerHeight: CGFloat, topSafeArea: CGFloat) -> CGFloat {
        if prefersLargeInitialHeight || (canExpandToLarge && isExpandedToLarge) {
            return largeHeight(for: containerHeight, topSafeArea: topSafeArea)
        }
        return mediumHeight(for: containerHeight)
    }

    var body: some View {
        ZStack {
            Color.clear
                .allowsHitTesting(false)
                .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: {
                    containerSafeAreaInsets = $0
                }

            GeometryReader { proxy in
                let containerWidth = max(proxy.size.width, 1)
                let containerHeight = max(proxy.size.height, 1)
                let topSafeArea = containerSafeAreaInsets.top
                let baseHeight = targetHeight(for: containerHeight, topSafeArea: topSafeArea)
                let maxSheetHeight = largeHeight(for: containerHeight, topSafeArea: topSafeArea)
                let effectiveHeight: CGFloat = {
                    if dragTranslationY < 0 {
                        let upward = -dragTranslationY
                        if canExpandToLarge && !isExpandedToLarge {
                            return max(min(baseHeight + upward, maxSheetHeight), 1)
                        }
                        return max(min(baseHeight + upward * 0.22, maxSheetHeight), 1)
                    }
                    return max(baseHeight, 1)
                }()
                let downwardOffset = max(dragTranslationY, 0)
                let backdropOpacity: Double = isBackdropVisible ? (isVideoAnchored ? 0.16 : 0.28) : 0

                ZStack(alignment: .bottom) {
                    Color.black.opacity(backdropOpacity)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            onDismiss()
                        }
                        .accessibilityLabel("关闭弹窗")
                        .accessibilityAddTraits(.isButton)

                    VStack(spacing: 0) {
                        grabberHandle(containerHeight: containerHeight, topSafeArea: topSafeArea, baseHeight: baseHeight)
                        sheetContent()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .safeAreaPadding(.bottom, containerSafeAreaInsets.bottom)
                            .safeAreaPadding(.leading, containerSafeAreaInsets.leading)
                            .safeAreaPadding(.trailing, containerSafeAreaInsets.trailing)
                    }
                    .frame(width: containerWidth, height: effectiveHeight, alignment: .top)
                    .background(
                        UnevenRoundedRectangle(
                            topLeadingRadius: 28,
                            bottomLeadingRadius: 0,
                            bottomTrailingRadius: 0,
                            topTrailingRadius: 28,
                            style: .continuous
                        )
                        .fill(Color(.systemGroupedBackground))
                        .overlay(alignment: .top) {
                            UnevenRoundedRectangle(
                                topLeadingRadius: 28,
                                bottomLeadingRadius: 0,
                                bottomTrailingRadius: 0,
                                topTrailingRadius: 28,
                                style: .continuous
                            )
                            .strokeBorder(
                                colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06),
                                lineWidth: 0.5
                            )
                        }
                    )
                    .clipShape(
                        UnevenRoundedRectangle(
                            topLeadingRadius: 28,
                            bottomLeadingRadius: 0,
                            bottomTrailingRadius: 0,
                            topTrailingRadius: 28,
                            style: .continuous
                        )
                    )
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.42 : 0.16), radius: 18, x: 0, y: -4)
                    .offset(y: downwardOffset)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            .ignoresSafeArea(.container, edges: .all)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.22)) {
                isBackdropVisible = true
            }
        }
    }

    private func grabberHandle(containerHeight: CGFloat, topSafeArea: CGFloat, baseHeight: CGFloat) -> some View {
        ZStack {
            Capsule()
                .fill(Color(.tertiaryLabel))
                .frame(width: 38, height: 5)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 22)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged { value in
                    dragTranslationY = value.translation.height
                }
                .onEnded { value in
                    let translation = value.translation.height
                    let predicted = value.predictedEndTranslation.height
                    if canExpandToLarge {
                        if !isExpandedToLarge, (translation < -60 || predicted < -140) {
                            withAnimation(.snappy(duration: 0.26, extraBounce: 0)) {
                                isExpandedToLarge = true
                                dragTranslationY = 0
                            }
                            return
                        }
                        if isExpandedToLarge, (translation > 70 || predicted > 160) {
                            let medium = mediumHeight(for: containerHeight)
                            let large = largeHeight(for: containerHeight, topSafeArea: topSafeArea)
                            if translation > (large - medium) + 90 || predicted > large * 0.65 {
                                dragTranslationY = 0
                                onDismiss()
                            } else {
                                withAnimation(.snappy(duration: 0.26, extraBounce: 0)) {
                                    isExpandedToLarge = false
                                    dragTranslationY = 0
                                }
                            }
                            return
                        }
                    }
                    if translation > min(baseHeight * 0.28, 120) || predicted > 240 {
                        dragTranslationY = 0
                        onDismiss()
                    } else {
                        withAnimation(.snappy(duration: 0.24, extraBounce: 0)) {
                            dragTranslationY = 0
                        }
                    }
                }
        )
        .accessibilityHidden(true)
    }
}

private struct AppFullWidthSheetPresentationModifier: ViewModifier {
    let fallbackWidth: CGFloat?

    func body(content: Content) -> some View {
        content
            .presentationSizing(AppFullWidthSheetPresentationSizing(fallbackWidth: fallbackWidth))
            .background {
                AppFullWidthSheetConfigurator()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
    }
}

private struct AppFullWidthVideoSheetPresentedModifier<SheetContent: View>: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.isDuoFoldedCoverDisplay) private var isDuoFoldedCoverDisplay
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoUnfoldedInnerDisplay
    @Binding var isPresented: Bool
    let context: AppVideoSheetContext
    let kind: AppSheetPresentationKind
    let allowBackgroundInteraction: Bool
    let shortContentFraction: CGFloat
    let customDetents: Set<PresentationDetent>?
    let sheetContent: () -> SheetContent

    private var usesFullWidthCover: Bool {
        AppSheetSizingPolicy.usesFullWidthBottomSheetCover(
            horizontalSizeClass: horizontalSizeClass,
            isDuoDisplayHint: isDuoFoldedCoverDisplay || isDuoUnfoldedInnerDisplay,
            context: context
        )
    }

    func body(content: Content) -> some View {
        let belowHeight = context.belowVideoDetentHeight
        let portraitMaxFraction = context.isPortraitVideo ? AppSheetSizingPolicy.portraitVideoSheetMaxFraction : nil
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
            get: { !usesFullWidthCover && isPresented },
            set: { newValue in if !newValue { isPresented = false } }
        )
        let coverIsPresented = Binding<Bool>(
            get: { usesFullWidthCover && isPresented },
            set: { newValue in if !newValue { isPresented = false } }
        )

        content
            .sheet(isPresented: sheetIsPresented) {
                sheetContent()
                    .softTopScrollEdgeContainer()
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .presentationDetents(detents)
                    .presentationDragIndicator(.visible)
                    .appFullWidthSheetPresentation(fallbackWidth: context.containerWidth > 0 ? context.containerWidth : nil)
                    .modifier(
                        AppSheetBackgroundInteractionModifier(
                            enabled: allowBackgroundInteraction,
                            availableDetents: detents,
                            upThroughDetent: interactionDetent
                        )
                    )
            }
            .fullScreenCover(isPresented: coverIsPresented) {
                AppFullWidthBottomSheetShell(
                    belowVideoHeight: belowHeight,
                    portraitVideoMaxFraction: portraitMaxFraction,
                    prefersLargeInitialHeight: kind == .detailContent,
                    isVideoAnchored: belowHeight != nil || portraitMaxFraction != nil,
                    onDismiss: { isPresented = false }
                ) {
                    sheetContent()
                        .softTopScrollEdgeContainer()
                        .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                        .environment(\.videoDetailSplitColumnOverlay, nil)
                        .environment(\.videoDetailSplitSheetDismiss, nil)
                }
                .presentationBackground(.clear)
            }
    }
}

private struct AppFullWidthVideoSheetItemModifier<Item: Identifiable, SheetContent: View>: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.isDuoFoldedCoverDisplay) private var isDuoFoldedCoverDisplay
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoUnfoldedInnerDisplay
    @Binding var item: Item?
    let context: AppVideoSheetContext
    let kind: AppSheetPresentationKind
    let allowBackgroundInteraction: Bool
    let shortContentFraction: CGFloat
    let customDetents: Set<PresentationDetent>?
    let sheetContent: (Item) -> SheetContent

    private var usesFullWidthCover: Bool {
        AppSheetSizingPolicy.usesFullWidthBottomSheetCover(
            horizontalSizeClass: horizontalSizeClass,
            isDuoDisplayHint: isDuoFoldedCoverDisplay || isDuoUnfoldedInnerDisplay,
            context: context
        )
    }

    func body(content: Content) -> some View {
        let belowHeight = context.belowVideoDetentHeight
        let portraitMaxFraction = context.isPortraitVideo ? AppSheetSizingPolicy.portraitVideoSheetMaxFraction : nil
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
            get: { !usesFullWidthCover ? item : nil },
            set: { newValue in if newValue == nil { item = nil } }
        )
        let coverItem = Binding<Item?>(
            get: { usesFullWidthCover ? item : nil },
            set: { newValue in if newValue == nil { item = nil } }
        )

        content
            .sheet(item: sheetItem) { current in
                sheetContent(current)
                    .softTopScrollEdgeContainer()
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .presentationDetents(detents)
                    .presentationDragIndicator(.visible)
                    .appFullWidthSheetPresentation(fallbackWidth: context.containerWidth > 0 ? context.containerWidth : nil)
                    .modifier(
                        AppSheetBackgroundInteractionModifier(
                            enabled: allowBackgroundInteraction,
                            availableDetents: detents,
                            upThroughDetent: interactionDetent
                        )
                    )
            }
            .fullScreenCover(item: coverItem) { current in
                AppFullWidthBottomSheetShell(
                    belowVideoHeight: belowHeight,
                    portraitVideoMaxFraction: portraitMaxFraction,
                    prefersLargeInitialHeight: kind == .detailContent,
                    isVideoAnchored: belowHeight != nil || portraitMaxFraction != nil,
                    onDismiss: { item = nil }
                ) {
                    sheetContent(current)
                        .softTopScrollEdgeContainer()
                        .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                        .environment(\.videoDetailSplitColumnOverlay, nil)
                        .environment(\.videoDetailSplitSheetDismiss, nil)
                }
                .presentationBackground(.clear)
            }
    }
}

private struct AppFullWidthCommentSheetItemModifier<Item: Identifiable, SheetContent: View>: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.isDuoFoldedCoverDisplay) private var isDuoFoldedCoverDisplay
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoUnfoldedInnerDisplay
    @Binding var item: Item?
    let sheetContent: (Item) -> SheetContent

    private var usesFullWidthCover: Bool {
        AppSheetSizingPolicy.usesFullWidthBottomSheetCover(
            horizontalSizeClass: horizontalSizeClass,
            isDuoDisplayHint: isDuoFoldedCoverDisplay || isDuoUnfoldedInnerDisplay
        )
    }

    func body(content: Content) -> some View {
        let sheetItem = Binding<Item?>(
            get: { !usesFullWidthCover ? item : nil },
            set: { newValue in if newValue == nil { item = nil } }
        )
        let coverItem = Binding<Item?>(
            get: { usesFullWidthCover ? item : nil },
            set: { newValue in if newValue == nil { item = nil } }
        )

        content
            .sheet(item: sheetItem) { current in
                sheetContent(current)
            }
            .fullScreenCover(item: coverItem) { current in
                AppFullWidthBottomSheetShell(
                    belowVideoHeight: nil,
                    portraitVideoMaxFraction: nil,
                    prefersLargeInitialHeight: false,
                    isVideoAnchored: false,
                    onDismiss: { item = nil }
                ) {
                    sheetContent(current)
                        .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                        .environment(\.videoDetailSplitColumnOverlay, nil)
                        .environment(\.videoDetailSplitSheetDismiss, nil)
                }
                .presentationBackground(.clear)
            }
    }
}

private struct AppSheetBackgroundInteractionModifier: ViewModifier {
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

    func appFullWidthSheetPresentation(fallbackWidth: CGFloat? = nil) -> some View {
        modifier(AppFullWidthSheetPresentationModifier(fallbackWidth: fallbackWidth))
    }

    func appFullWidthVideoSheet<SheetContent: View>(
        isPresented: Binding<Bool>,
        context: AppVideoSheetContext,
        kind: AppSheetPresentationKind = .mediumOrLarge,
        allowBackgroundInteraction: Bool = true,
        shortContentFraction: CGFloat = 0.42,
        customDetents: Set<PresentationDetent>? = nil,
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
