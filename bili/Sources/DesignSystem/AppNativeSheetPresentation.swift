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

    @ViewBuilder
    func body(content: Content) -> some View {
        let base = content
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

struct AppSplitCommentsSheetPresentationSizing: PresentationSizing, Sendable {
    let targetWidth: CGFloat
    let targetHeight: CGFloat?

    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        ProposedViewSize(width: max(targetWidth, 300), height: targetHeight)
    }
}

private struct AppSplitCommentsSheetConfigurator: UIViewControllerRepresentable {
    let targetWidth: CGFloat
    let targetHeight: CGFloat?
    weak var anchorView: UIView?

    func makeUIViewController(context _: Context) -> Controller {
        Controller(targetWidth: targetWidth, targetHeight: targetHeight, anchorView: anchorView)
    }

    func updateUIViewController(_ uiViewController: Controller, context _: Context) {
        uiViewController.targetWidth = targetWidth
        uiViewController.targetHeight = targetHeight
        uiViewController.anchorView = anchorView
        uiViewController.applySplitCommentsSheetLayoutIfNeeded()
    }

    final class Controller: UIViewController {
        private final class AnchorProbeView: UIView {
            var onWindowOrLayoutChange: (() -> Void)?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                if window != nil {
                    onWindowOrLayoutChange?()
                }
            }

            override func didMoveToSuperview() {
                super.didMoveToSuperview()
                if superview != nil {
                    onWindowOrLayoutChange?()
                }
            }

            override func layoutSubviews() {
                super.layoutSubviews()
                onWindowOrLayoutChange?()
            }
        }

        private final class ObserverView: UIView {
            var onLayoutOrSafeAreaChange: (() -> Void)?

            override func safeAreaInsetsDidChange() {
                super.safeAreaInsetsDidChange()
                onLayoutOrSafeAreaChange?()
            }

            override func layoutSubviews() {
                super.layoutSubviews()
                onLayoutOrSafeAreaChange?()
            }
        }

        var targetWidth: CGFloat
        var targetHeight: CGFloat?
        weak var anchorView: UIView?
        private weak var installedObserverView: ObserverView?

        init(targetWidth: CGFloat, targetHeight: CGFloat?, anchorView: UIView?) {
            self.targetWidth = targetWidth
            self.targetHeight = targetHeight
            self.anchorView = anchorView
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func loadView() {
            let view = AnchorProbeView(frame: .zero)
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            view.onWindowOrLayoutChange = { [weak self] in
                self?.applySplitCommentsSheetLayoutIfNeeded()
                DispatchQueue.main.async { [weak self] in
                    self?.applySplitCommentsSheetLayoutIfNeeded()
                }
            }
            self.view = view
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent != nil {
                applySplitCommentsSheetLayoutIfNeeded()
                DispatchQueue.main.async { [weak self] in
                    self?.applySplitCommentsSheetLayoutIfNeeded()
                }
            }
        }

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            applySplitCommentsSheetLayoutIfNeeded()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            applySplitCommentsSheetLayoutIfNeeded()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            applySplitCommentsSheetLayoutIfNeeded()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            applySplitCommentsSheetLayoutIfNeeded()
        }

        override func viewSafeAreaInsetsDidChange() {
            super.viewSafeAreaInsetsDidChange()
            applySplitCommentsSheetLayoutIfNeeded()
        }

        override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            coordinator.animate(
                alongsideTransition: { [weak self] _ in self?.applySplitCommentsSheetLayoutIfNeeded() },
                completion: { [weak self] _ in self?.applySplitCommentsSheetLayoutIfNeeded() }
            )
        }

        func applySplitCommentsSheetLayoutIfNeeded() {
            guard let presentedVC = enclosingSheetPresentedController(),
                  let sheet = presentedVC.sheetPresentationController
            else {
                return
            }
            installObserverIfNeeded(on: presentedVC)
            let clampedWidth = max(targetWidth.rounded(), 300)
            let resolvedHeight: CGFloat = {
                if let targetHeight, targetHeight.isFinite, targetHeight > 0 {
                    return targetHeight.rounded()
                }
                let containerHeight = sheet.containerView?.bounds.height
                    ?? presentedVC.viewIfLoaded?.window?.bounds.height
                    ?? 0
                return containerHeight > 200 ? (containerHeight - 16).rounded() : presentedVC.preferredContentSize.height
            }()
            if sheet.prefersPageSizing {
                sheet.prefersPageSizing = false
            }
            if !sheet.prefersEdgeAttachedInCompactHeight {
                sheet.prefersEdgeAttachedInCompactHeight = true
            }
            if !sheet.widthFollowsPreferredContentSizeWhenEdgeAttached {
                sheet.widthFollowsPreferredContentSizeWhenEdgeAttached = true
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
            if abs(presentedVC.preferredContentSize.width - clampedWidth) > 0.5
                || (resolvedHeight > 0 && abs(presentedVC.preferredContentSize.height - resolvedHeight) > 0.5)
            {
                presentedVC.preferredContentSize = CGSize(
                    width: clampedWidth,
                    height: resolvedHeight > 0 ? resolvedHeight : presentedVC.preferredContentSize.height
                )
            }
            var visited = Set<ObjectIdentifier>()
            neutralizeTrailingSafeArea(in: presentedVC, visited: &visited)
            if let rootView = presentedVC.viewIfLoaded {
                neutralizeTrailingSafeAreaInViewTree(rootView, visited: &visited)
            }
        }

        private func installObserverIfNeeded(on presentedVC: UIViewController) {
            guard installedObserverView?.superview !== presentedVC.view else { return }
            installedObserverView?.removeFromSuperview()
            let observer = ObserverView(frame: presentedVC.view.bounds)
            observer.backgroundColor = .clear
            observer.isUserInteractionEnabled = false
            observer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            observer.onLayoutOrSafeAreaChange = { [weak self, weak presentedVC] in
                guard let self, let presentedVC else { return }
                var visited = Set<ObjectIdentifier>()
                self.neutralizeTrailingSafeArea(in: presentedVC, visited: &visited)
                if let rootView = presentedVC.viewIfLoaded {
                    self.neutralizeTrailingSafeAreaInViewTree(rootView, visited: &visited)
                }
            }
            presentedVC.view.insertSubview(observer, at: 0)
            installedObserverView = observer
        }

        private func neutralizeTrailingSafeArea(
            in controller: UIViewController,
            visited: inout Set<ObjectIdentifier>
        ) {
            let id = ObjectIdentifier(controller)
            guard visited.insert(id).inserted, controller.isViewLoaded else { return }
            let baseRight = controller.view.safeAreaInsets.right - controller.additionalSafeAreaInsets.right
            let targetAdditionalRight = baseRight > 0.5 ? -baseRight : 0
            if abs(controller.additionalSafeAreaInsets.right - targetAdditionalRight) > 0.5 {
                controller.additionalSafeAreaInsets.right = targetAdditionalRight
            }
            for child in controller.children {
                neutralizeTrailingSafeArea(in: child, visited: &visited)
            }
        }

        private func neutralizeTrailingSafeAreaInViewTree(
            _ view: UIView,
            visited: inout Set<ObjectIdentifier>
        ) {
            if let owningVC = view.next as? UIViewController, owningVC.viewIfLoaded === view {
                neutralizeTrailingSafeArea(in: owningVC, visited: &visited)
            }
            for subview in view.subviews {
                neutralizeTrailingSafeAreaInViewTree(subview, visited: &visited)
            }
        }

        private func enclosingSheetPresentedController() -> UIViewController? {
            var candidate: UIViewController?
            var responder: UIResponder? = viewIfLoaded ?? self
            while let current = responder {
                if let vc = current as? UIViewController {
                    if vc.sheetPresentationController != nil {
                        candidate = vc
                    }
                    if vc.presentingViewController != nil, vc.sheetPresentationController != nil {
                        return vc
                    }
                }
                responder = current.next
            }
            var cursor: UIViewController? = self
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

private struct AppSplitCommentsSheetPresentationModifier: ViewModifier {
    let targetWidth: CGFloat
    let targetHeight: CGFloat?
    weak var anchorView: UIView?

    @ViewBuilder
    func body(content: Content) -> some View {
        let configured = content
            .ignoresSafeArea(.container, edges: .trailing)
            .environment(\.usesSplitCommentsTopBarChrome, true)
            .environment(\.videoDetailStandardHorizontalInset, 14)
            .presentationSizing(
                AppSplitCommentsSheetPresentationSizing(targetWidth: targetWidth, targetHeight: targetHeight)
            )
            .background {
                AppSplitCommentsSheetConfigurator(
                    targetWidth: targetWidth,
                    targetHeight: targetHeight,
                    anchorView: anchorView
                )
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
            }
        if #available(iOS 27.0, *) {
            configured.presentationPlacement(.trailing)
        } else {
            configured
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
        let portraitMaxFraction =
            (!usesSplitCommentsSheet && context.isPortraitVideo)
            ? AppSheetSizingPolicy.portraitVideoSheetMaxFraction : nil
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
                let baseSheet = sheetContent(current)
                    .softTopScrollEdgeContainer()
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .environment(\.videoDetailSplitColumnOverlay, nil)
                    .environment(\.videoDetailSplitSheetDismiss, nil)
                    .presentationDetents(detents)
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
                            targetWidth: splitSheetWidth,
                            targetHeight: splitSheetHeight,
                            anchorView: splitCommentsAnchorView
                        )
                    )
                } else {
                    baseSheet.appFullWidthSheetPresentation(
                        fallbackWidth: context.containerWidth > 0 ? context.containerWidth : nil
                    )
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
