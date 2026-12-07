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
    var splitCommentsWidth: CGFloat = 0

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

    var resolvedSplitCommentsWidth: CGFloat {
        if splitCommentsWidth.isFinite, splitCommentsWidth >= 300 {
            return splitCommentsWidth
        }
        return AdaptiveLayoutPolicy.videoDetailSplitColumnWidths(
            totalWidth: max(containerWidth, AdaptiveLayoutPolicy.videoDetailSplitMinWidth)
        ).contentColumnWidth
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
    @Entry var usesSplitCommentsTopBarChrome = false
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
    @Environment(\.usesSplitCommentsTopBarChrome) private var usesSplitCommentsTopBarChrome
    let title: String
    let closeAccessibilityIdentifier: String
    let onClose: () -> Void
    let trailingContent: TrailingContent

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .softTopScrollEdgeContainer()
            .nativeBottomScrollEdgeBlur(isEnabled: !usesSplitCommentsTopBarChrome)
            .toolbar {
                if usesSplitCommentsTopBarChrome {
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
                } else {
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
            .toolbarVisibility(usesSplitCommentsTopBarChrome ? .hidden : .automatic, for: .bottomBar)
    }
}

private struct AppNativeSheetRootCloseOnlyChromeModifier: ViewModifier {
    @Environment(\.usesSplitCommentsTopBarChrome) private var usesSplitCommentsTopBarChrome
    let title: String
    let closeAccessibilityIdentifier: String
    let onClose: () -> Void

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .softTopScrollEdgeContainer()
            .nativeBottomScrollEdgeBlur(isEnabled: !usesSplitCommentsTopBarChrome)
            .toolbar {
                if usesSplitCommentsTopBarChrome {
                    ToolbarItem(placement: .topBarLeading) {
                        AppSheetCloseButton(
                            action: onClose,
                            accessibilityIdentifier: closeAccessibilityIdentifier
                        )
                    }
                } else {
                    ToolbarItem(placement: .bottomBar) {
                        AppSheetCloseButton(
                            action: onClose,
                            accessibilityIdentifier: closeAccessibilityIdentifier
                        )
                    }
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                }
            }
            .toolbarVisibility(usesSplitCommentsTopBarChrome ? .hidden : .automatic, for: .bottomBar)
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

private struct AppSplitCommentsSheetPresenter<Item: Identifiable, SheetContent: View>: UIViewControllerRepresentable {
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.appThemeTintColor) private var appThemeTintColor
    @Environment(\.openAppURLAction) private var openAppURL
    @Binding var item: Item?
    let isActive: Bool
    let targetWidth: CGFloat
    let targetHeight: CGFloat?
    weak var anchorView: UIView?
    let sheetContent: (Item) -> SheetContent

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context _: Context) -> PresenterViewController {
        let controller = PresenterViewController()
        controller.view.backgroundColor = .clear
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    func updateUIViewController(_ uiViewController: PresenterViewController, context: Context) {
        let colorScheme = appContentColorScheme ?? inheritedColorScheme
        let itemBinding = $item
        context.coordinator.update(
            item: isActive ? item : nil,
            dismissAnimated: isActive,
            colorScheme: colorScheme,
            appThemeTintColor: appThemeTintColor,
            openAppURL: openAppURL,
            targetWidth: targetWidth,
            targetHeight: targetHeight,
            anchorView: anchorView,
            presenter: uiViewController,
            onDismiss: {
                if itemBinding.wrappedValue != nil { itemBinding.wrappedValue = nil }
            },
            sheetContent: sheetContent
        )
    }

    static func dismantleUIViewController(_ uiViewController: PresenterViewController, coordinator: Coordinator) {
        coordinator.dismantle()
    }

    final class PresenterViewController: UIViewController {}

    private final class SplitCommentsSheetHostingController: UIHostingController<AnyView> {
        override func viewSafeAreaInsetsDidChange() {
            super.viewSafeAreaInsetsDidChange()
            neutralizeInheritedTrailingVerticalBarSafeAreaIfNeeded()
        }

        override func viewWillLayoutSubviews() {
            super.viewWillLayoutSubviews()
            neutralizeInheritedTrailingVerticalBarSafeAreaIfNeeded()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            neutralizeInheritedTrailingVerticalBarSafeAreaIfNeeded()
        }

        private func neutralizeInheritedTrailingVerticalBarSafeAreaIfNeeded() {
            neutralizeTrailingSafeArea(in: self)
        }

        private func neutralizeTrailingSafeArea(in controller: UIViewController) {
            guard controller.isViewLoaded else { return }
            let baseRight = controller.view.safeAreaInsets.right - controller.additionalSafeAreaInsets.right
            let targetAdditionalRight = baseRight > 0.5 ? -baseRight : 0
            if abs(controller.additionalSafeAreaInsets.right - targetAdditionalRight) > 0.5 {
                controller.additionalSafeAreaInsets.right = targetAdditionalRight
            }
            for child in controller.children {
                neutralizeTrailingSafeArea(in: child)
            }
        }
    }

    final class Coordinator: NSObject, UISheetPresentationControllerDelegate {
        private weak var presentedController: SplitCommentsSheetHostingController?
        private var presentedItemID: AnyHashable?
        private var pendingPresentationTask: Task<Void, Never>?
        private var onDismiss: (() -> Void)?

        func dismantle() {
            pendingPresentationTask?.cancel()
            pendingPresentationTask = nil
            onDismiss = nil
            if let controller = presentedController {
                presentedController = nil
                presentedItemID = nil
                if controller.presentingViewController != nil || controller.isBeingPresented {
                    controller.dismiss(animated: false)
                }
            }
        }

        func update(
            item: Item?,
            dismissAnimated: Bool,
            colorScheme: ColorScheme,
            appThemeTintColor: Color,
            openAppURL: ((URL) -> Void)?,
            targetWidth: CGFloat,
            targetHeight: CGFloat?,
            anchorView: UIView?,
            presenter: UIViewController,
            onDismiss: @escaping () -> Void,
            sheetContent: (Item) -> SheetContent
        ) {
            self.onDismiss = onDismiss
            guard let item else {
                pendingPresentationTask?.cancel()
                pendingPresentationTask = nil
                guard let controller = presentedController else { return }
                presentedController = nil
                presentedItemID = nil
                if controller.presentingViewController != nil || controller.isBeingPresented {
                    controller.dismiss(animated: dismissAnimated)
                }
                return
            }

            let clampedWidth = max(targetWidth.rounded(), 300)
            let resolvedHeight: CGFloat = {
                if let targetHeight, targetHeight.isFinite, targetHeight > 0 {
                    return targetHeight.rounded()
                }
                let windowHeight = presenter.viewIfLoaded?.window?.bounds.height
                    ?? UIApplication.shared.playbackDetailForegroundKeyWindow?.bounds.height
                    ?? 669
                return max((windowHeight - 16).rounded(), 420)
            }()

            let wrappedView = AnyView(
                sheetContent(item)
                    .softTopScrollEdgeContainer()
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .environment(\.usesSplitCommentsTopBarChrome, true)
                    .environment(\.videoDetailSplitColumnOverlay, nil)
                    .environment(\.videoDetailSplitSheetDismiss, onDismiss)
                    .environment(\.videoDetailStandardHorizontalInset, 14)
                    .environment(\.colorScheme, colorScheme)
                    .environment(\.appContentColorScheme, colorScheme)
                    .environment(\.appThemeTintColor, appThemeTintColor)
                    .environment(\.openAppURLAction, openAppURL)
                    .preferredColorScheme(colorScheme)
            )

            let itemID = AnyHashable(item.id)
            if let existing = presentedController, presentedItemID == itemID {
                existing.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
                existing.rootView = wrappedView
                configureSheet(
                    existing, width: clampedWidth, height: resolvedHeight, anchorView: anchorView, animateChange: true)
                return
            }

            if let existing = presentedController {
                presentedController = nil
                presentedItemID = nil
                if existing.presentingViewController != nil || existing.isBeingPresented {
                    existing.dismiss(animated: false)
                }
            }

            let host = SplitCommentsSheetHostingController(rootView: wrappedView)
            host.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
            host.modalPresentationStyle = .pageSheet
            configureSheet(host, width: clampedWidth, height: resolvedHeight, anchorView: anchorView, animateChange: false)
            presentedController = host
            presentedItemID = itemID
            presentWhenAvailable(host, from: presenter)
        }

        private func configureSheet(
            _ controller: UIViewController,
            width: CGFloat,
            height: CGFloat,
            anchorView: UIView?,
            animateChange: Bool
        ) {
            let apply = {
                if abs(controller.preferredContentSize.width - width) > 0.5
                    || abs(controller.preferredContentSize.height - height) > 0.5
                {
                    controller.preferredContentSize = CGSize(width: width, height: height)
                }
                guard let sheet = controller.sheetPresentationController else { return }
                sheet.delegate = self
                if sheet.prefersPageSizing {
                    sheet.prefersPageSizing = false
                }
                if !sheet.prefersEdgeAttachedInCompactHeight {
                    sheet.prefersEdgeAttachedInCompactHeight = true
                }
                if !sheet.widthFollowsPreferredContentSizeWhenEdgeAttached {
                    sheet.widthFollowsPreferredContentSizeWhenEdgeAttached = true
                }
                if sheet.detents.count != 1 || sheet.detents.first?.identifier != .large {
                    sheet.detents = [.large()]
                }
                if !sheet.prefersGrabberVisible {
                    sheet.prefersGrabberVisible = true
                }
                if sheet.largestUndimmedDetentIdentifier != .large {
                    sheet.largestUndimmedDetentIdentifier = .large
                }
                if #available(iOS 27.0, *) {
                    if sheet.sourceView != nil {
                        sheet.sourceView = nil
                    }
                    if sheet.preferredPlacement != .trailing {
                        sheet.preferredPlacement = .trailing
                    }
                } else if let anchorView, anchorView.window != nil, sheet.sourceView !== anchorView {
                    sheet.sourceView = anchorView
                }
            }
            if animateChange, let sheet = controller.sheetPresentationController {
                sheet.animateChanges { apply() }
            } else {
                apply()
            }
        }

        private func presentWhenAvailable(_ host: SplitCommentsSheetHostingController, from presenter: UIViewController) {
            pendingPresentationTask?.cancel()
            pendingPresentationTask = Task { @MainActor [weak self, weak presenter] in
                guard let self else { return }
                while !Task.isCancelled {
                    guard let presenter, self.presentedController === host else { return }
                    var root = presenter
                    while let parent = root.parent { root = parent }
                    if root.viewIfLoaded?.window != nil, root.presentedViewController == nil,
                        root.transitionCoordinator == nil, !root.isBeingPresented, !root.isBeingDismissed
                    {
                        root.present(host, animated: true)
                        self.pendingPresentationTask = nil
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            pendingPresentationTask?.cancel()
            pendingPresentationTask = nil
            presentedController = nil
            presentedItemID = nil
            onDismiss?()
        }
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
    @Binding var isPresented: Bool
    let context: AppVideoSheetContext
    let kind: AppSheetPresentationKind
    let allowBackgroundInteraction: Bool
    let shortContentFraction: CGFloat
    let customDetents: Set<PresentationDetent>?
    let sheetContent: () -> SheetContent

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

        content
            .sheet(isPresented: $isPresented) {
                sheetContent()
                    .softTopScrollEdgeContainer()
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .environment(\.videoDetailSplitColumnOverlay, nil)
                    .environment(\.videoDetailSplitSheetDismiss, nil)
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
    }
}

private struct AppFullWidthVideoSheetItemModifier<Item: Identifiable, SheetContent: View>: ViewModifier {
    @Binding var item: Item?
    let context: AppVideoSheetContext
    let kind: AppSheetPresentationKind
    let allowBackgroundInteraction: Bool
    let shortContentFraction: CGFloat
    let customDetents: Set<PresentationDetent>?
    let anchorsToSplitCommentsColumn: Bool
    weak var splitCommentsAnchorView: UIView?
    let sheetContent: (Item) -> SheetContent

    func body(content: Content) -> some View {
        let usesSplitCommentsSheet =
            anchorsToSplitCommentsColumn && context.adaptiveMode == .twoColumnSplit && !context.usesFullscreenLayout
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
        let standardSheetItem = Binding<Item?>(
            get: { usesSplitCommentsSheet ? nil : item },
            set: { newValue in
                if !usesSplitCommentsSheet { item = newValue }
            }
        )
        let splitSheetWidth = max((context.resolvedSplitCommentsWidth - 12).rounded(), 300)
        let splitSheetHeight: CGFloat? = context.containerHeight > 200
            ? (context.containerHeight - 16).rounded() : nil

        content
            .sheet(item: standardSheetItem) { current in
                sheetContent(current)
                    .softTopScrollEdgeContainer()
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .environment(\.videoDetailSplitColumnOverlay, nil)
                    .environment(\.videoDetailSplitSheetDismiss, nil)
                    .presentationDetents(detents)
                    .presentationDragIndicator(.visible)
                    .appFullWidthSheetPresentation(
                        fallbackWidth: context.containerWidth > 0 ? context.containerWidth : nil
                    )
                    .modifier(
                        AppSheetBackgroundInteractionModifier(
                            enabled: allowBackgroundInteraction,
                            availableDetents: detents,
                            upThroughDetent: interactionDetent
                        )
                    )
            }
            .background {
                if anchorsToSplitCommentsColumn {
                    AppSplitCommentsSheetPresenter(
                        item: $item,
                        isActive: usesSplitCommentsSheet,
                        targetWidth: splitSheetWidth,
                        targetHeight: splitSheetHeight,
                        anchorView: splitCommentsAnchorView,
                        sheetContent: sheetContent
                    )
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                }
            }
    }
}

private struct AppFullWidthCommentSheetItemModifier<Item: Identifiable, SheetContent: View>: ViewModifier {
    @Binding var item: Item?
    let sheetContent: (Item) -> SheetContent

    func body(content: Content) -> some View {
        content
            .sheet(item: $item) { current in
                sheetContent(current)
                    .environment(\.videoDetailSplitColumnOverlay, nil)
                    .environment(\.videoDetailSplitSheetDismiss, nil)
                    .appFullWidthSheetPresentation()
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
        anchorsToSplitCommentsColumn: Bool = false,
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
