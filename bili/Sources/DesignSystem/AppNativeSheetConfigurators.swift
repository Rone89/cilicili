import Combine
import SwiftUI
import UIKit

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
    var maxAllowedHeight: CGFloat? = nil

    func makeUIViewController(context _: Context) -> Controller {
        Controller(maxAllowedHeight: maxAllowedHeight)
    }
    func updateUIViewController(_ uiViewController: Controller, context _: Context) {
        uiViewController.maxAllowedHeight = maxAllowedHeight
        uiViewController.applyFullWidthIfNeeded()
    }
    static func dismantleUIViewController(_ uiViewController: Controller, coordinator _: ()) {
        uiViewController.tearDownObservations()
    }

    final class Controller: UIViewController {
        var maxAllowedHeight: CGFloat?
        private var isApplying = false
        private var installedContainerObserverView: ObserverView?
        private weak var observedPresentedView: UIView?
        private var presentedBoundsObservation: NSKeyValueObservation?

        private final class ObserverView: UIView {
            var onLayoutOrSafeAreaChange: (() -> Void)?

            override func layoutSubviews() {
                super.layoutSubviews()
                onLayoutOrSafeAreaChange?()
            }

            override func safeAreaInsetsDidChange() {
                super.safeAreaInsetsDidChange()
                onLayoutOrSafeAreaChange?()
            }
        }

        init(maxAllowedHeight: CGFloat? = nil) {
            self.maxAllowedHeight = maxAllowedHeight
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func tearDownObservations() {
            presentedBoundsObservation?.invalidate()
            presentedBoundsObservation = nil
            observedPresentedView = nil
            installedContainerObserverView?.onLayoutOrSafeAreaChange = nil
            installedContainerObserverView?.removeFromSuperview()
            installedContainerObserverView = nil
        }

        override func loadView() {
            let view = UIView(frame: .zero)
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            self.view = view
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent != nil {
                applyFullWidthIfNeeded()
                DispatchQueue.main.async { [weak self] in
                    self?.applyFullWidthIfNeeded()
                }
            }
        }

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            applyFullWidthIfNeeded()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            applyFullWidthIfNeeded()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            applyFullWidthIfNeeded()
            DispatchQueue.main.async { [weak self] in
                self?.applyFullWidthIfNeeded()
            }
        }

        override func viewSafeAreaInsetsDidChange() {
            super.viewSafeAreaInsetsDidChange()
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

        private static func needsRegularVerticalOverride(_ overrides: UITraitOverrides) -> Bool {
            !overrides.contains(UITraitVerticalSizeClass.self) || overrides.verticalSizeClass != .regular
        }

        func applyFullWidthIfNeeded() {
            guard !isApplying else { return }
            guard let presentedVC = enclosingSheetPresentedController(),
                  let sheet = presentedVC.sheetPresentationController
            else {
                return
            }
            isApplying = true
            defer { isApplying = false }
            installObserversIfNeeded(sheet: sheet)
            let window = presentedVC.view.window ?? view.window ?? UIApplication.shared.playbackDetailForegroundKeyWindow
            let containerWidth = sheet.containerView?.bounds.width
                ?? window?.bounds.width
                ?? presentedVC.presentingViewController?.view.bounds.width
                ?? 0
            guard containerWidth.isFinite, containerWidth > 0 else { return }

            let windowSize = window?.bounds.size ?? sheet.containerView?.bounds.size ?? CGSize(width: containerWidth, height: 0)
            let idiom = window?.traitCollection.userInterfaceIdiom ?? UIDevice.current.userInterfaceIdiom
            let isDuoContainer = AdaptiveLayoutPolicy.isDuoDisplay(
                containerSize: windowSize,
                userInterfaceIdiom: idiom
            )
            let isPortraitDuoFoldedCover =
                AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(
                    containerSize: windowSize,
                    userInterfaceIdiom: idiom
                ) && windowSize.height > windowSize.width
            if isPortraitDuoFoldedCover {
                // iPhone Duo 折叠外屏 (466x678) 的物理场景在 iOS 27.1 下报告 verticalSizeClass == .compact，
                // 会导致 UISheetPresentationController 忽略自定义高度档位并允许/强制全屏展开。
                // 在竖向外屏下将弹窗宿主的 verticalSizeClass 覆盖为 .regular，使系统严格执行视频下方双档限高。
                if Self.needsRegularVerticalOverride(sheet.traitOverrides) {
                    sheet.traitOverrides.verticalSizeClass = .regular
                }
                if let containerView = sheet.containerView,
                   Self.needsRegularVerticalOverride(containerView.traitOverrides)
                {
                    containerView.traitOverrides.verticalSizeClass = .regular
                }
                if Self.needsRegularVerticalOverride(presentedVC.traitOverrides) {
                    presentedVC.traitOverrides.verticalSizeClass = .regular
                }
            }

            let usesRegularWidthContainer =
                presentedVC.presentingViewController?.traitCollection.horizontalSizeClass == .regular
                || window?.traitCollection.horizontalSizeClass == .regular
                || UIDevice.current.userInterfaceIdiom == .pad
                || isDuoContainer

            if let maxAllowedHeight, maxAllowedHeight.isFinite, maxAllowedHeight > 0 {
                let hasUncappedSystemDetent = sheet.detents.contains {
                    $0.identifier == .large || $0.identifier == .medium
                }
                if hasUncappedSystemDetent {
                    let ceiling = max(maxAllowedHeight.rounded(.down), 136)
                    let lower = min(max((ceiling * 0.68).rounded(.down), 136), max(ceiling - 44, 136))
                    let lowerID = UISheetPresentationController.Detent.Identifier(
                        "cc.bili.belowVideo.lower.\(Int(lower))"
                    )
                    let maxID = UISheetPresentationController.Detent.Identifier(
                        "cc.bili.belowVideo.max.\(Int(ceiling))"
                    )
                    sheet.detents =
                        (usesRegularWidthContainer && abs(ceiling - lower) >= 1)
                        ? [
                            .custom(identifier: lowerID) { _ in lower },
                            .custom(identifier: maxID) { _ in ceiling },
                        ]
                        : [.custom(identifier: maxID) { _ in ceiling }]
                    sheet.selectedDetentIdentifier = maxID
                    sheet.largestUndimmedDetentIdentifier = maxID
                }
            }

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
            if isDuoContainer {
                AppDuoSheetTrailingSafeAreaNeutralizer.neutralize(
                    presentedVC: presentedVC,
                    window: window,
                    containerView: sheet.containerView
                )
            }
        }

        private func installObserversIfNeeded(sheet: UISheetPresentationController) {
            if let containerView = sheet.containerView,
               installedContainerObserverView?.superview !== containerView
            {
                installedContainerObserverView?.onLayoutOrSafeAreaChange = nil
                installedContainerObserverView?.removeFromSuperview()
                let observer = ObserverView(frame: containerView.bounds)
                observer.backgroundColor = .clear
                observer.isUserInteractionEnabled = false
                observer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                observer.onLayoutOrSafeAreaChange = { [weak self] in
                    self?.applyFullWidthIfNeeded()
                }
                installedContainerObserverView = observer
                containerView.insertSubview(observer, at: 0)
            }
            if let presentedView = sheet.presentedView,
               observedPresentedView !== presentedView
            {
                presentedBoundsObservation?.invalidate()
                observedPresentedView = presentedView
                presentedBoundsObservation = presentedView.observe(\.bounds, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        self?.applyFullWidthIfNeeded()
                    }
                }
            }
        }

        private func enclosingSheetPresentedController() -> UIViewController? {
            appEnclosingPresentedSheetController()
        }
    }
}

private extension UIViewController {
    /// 安全定位实际被系统以 `UISheetPresentationController` 呈递的宿主 VC。
    /// - Important: 绝不在 `presentingViewController == nil` 的子 VC 上直接读取 `sheetPresentationController`，
    ///   否则 UIKit 会为 `0×0` 子 VC 惰性创建并缓存孤立的假 `UISheetPresentationController`，
    ///   导致后续所有 `verticalSizeClass` 覆盖、限高与安全区中和全部写入假对象而对真实弹窗失效。
    func appEnclosingPresentedSheetController() -> UIViewController? {
        var cursor: UIViewController? = self
        while let current = cursor {
            if current.presentingViewController != nil,
               let sheet = current.sheetPresentationController
            {
                return sheet.presentedViewController
            }
            cursor = current.parent
        }
        var responder: UIResponder? = viewIfLoaded ?? self
        while let current = responder {
            if let vc = current as? UIViewController,
               vc.presentingViewController != nil,
               let sheet = vc.sheetPresentationController
            {
                return sheet.presentedViewController
            }
            responder = current.next
        }
        return nil
    }
}

@MainActor enum AppDuoSheetTrailingSafeAreaNeutralizer {
    static func inheritedTrailingSafeArea(
        for controller: UIViewController,
        window: UIWindow?,
        containerView: UIView?
    ) -> CGFloat {
        guard controller.isViewLoaded, let view = controller.view, view.bounds.width > 10 else {
            return 0
        }
        let superviewRight = view.superview?.safeAreaInsets.right ?? 0
        let windowOverlapRight: CGFloat = {
            guard let window, window.bounds.width > 0 else { return 0 }
            let referenceSafeRight = max(window.safeAreaInsets.right, containerView?.safeAreaInsets.right ?? 0)
            guard referenceSafeRight > 0.5 else { return 0 }
            let frameInWindow = view.convert(view.bounds, to: window)
            let windowSafeRightEdge = window.bounds.maxX - referenceSafeRight
            return max(0, (frameInWindow.maxX - windowSafeRightEdge).rounded(.up))
        }()
        let resolved = max(superviewRight, windowOverlapRight)
        if resolved > 0.5 || view.superview != nil || window != nil {
            return resolved
        }
        let currentAdditional = controller.additionalSafeAreaInsets.right
        if currentAdditional >= -0.5 {
            return max(0, view.safeAreaInsets.right)
        }
        return max(0, view.safeAreaInsets.right - currentAdditional)
    }

    static func neutralize(
        presentedVC: UIViewController,
        window: UIWindow?,
        containerView: UIView?
    ) {
        guard presentedVC.isViewLoaded else { return }
        let inheritedRight = inheritedTrailingSafeArea(
            for: presentedVC,
            window: window,
            containerView: containerView
        )
        let targetAdditionalRight = inheritedRight > 0.5 ? -inheritedRight : 0
        if abs(presentedVC.additionalSafeAreaInsets.right - targetAdditionalRight) > 0.5 {
            presentedVC.additionalSafeAreaInsets.right = targetAdditionalRight
        }
        // iOS 27.1 的 UINavigationController 在 Duo 竖栏重叠时会向其子页 NavigationStackHostingController
        // 重新注入右侧竖栏安全区，并将子级 VC 的 systemMinimumLayoutMargins.trailing 置为 0pt（leading 仍为 16pt）。
        // 仅在根 presentedVC 与导航子页单次中和 inheritedRight（当脱离竖栏区域时全部清零），
        // 并用固定 top/bottom=0 的常量 directionalLayoutMargins 补齐对称 trailing，绝不读取回写避免安全区叠加。
        neutralizeNavigationDescendants(in: presentedVC, targetAdditionalRight: targetAdditionalRight)
        applySymmetricConstantHorizontalMarginsIfNeeded(in: presentedVC, active: inheritedRight > 0.5)
        let targetHorizontalListMargin = inheritedRight > 0.5
            ? symmetricHorizontalSystemMarginWhenTrailingCollapsed(in: presentedVC)
            : 0
        applyCompositionalListSymmetricHorizontalMargins(
            in: presentedVC.view,
            horizontalMargin: targetHorizontalListMargin
        )
    }

    private static let compensatedCollectionViews = NSMapTable<UICollectionView, NSNumber>.weakToStrongObjects()

    private static func neutralizeNavigationDescendants(
        in parent: UIViewController,
        targetAdditionalRight: CGFloat
    ) {
        for child in parent.children {
            if let nav = child as? UINavigationController {
                if abs(nav.additionalSafeAreaInsets.right) > 0.5 {
                    nav.additionalSafeAreaInsets.right = 0
                }
                for navChild in nav.children {
                    if abs(navChild.additionalSafeAreaInsets.right - targetAdditionalRight) > 0.5 {
                        navChild.additionalSafeAreaInsets.right = targetAdditionalRight
                    }
                    resetChildAdditionalTrailingSafeArea(in: navChild)
                }
            } else {
                if child.additionalSafeAreaInsets.right < -0.5 {
                    child.additionalSafeAreaInsets.right = 0
                }
                neutralizeNavigationDescendants(in: child, targetAdditionalRight: targetAdditionalRight)
            }
        }
    }

    private static func resetChildAdditionalTrailingSafeArea(in parent: UIViewController) {
        for child in parent.children {
            if child.additionalSafeAreaInsets.right < -0.5 {
                child.additionalSafeAreaInsets.right = 0
            }
            resetChildAdditionalTrailingSafeArea(in: child)
        }
    }

    private static func symmetricHorizontalSystemMarginWhenTrailingCollapsed(in controller: UIViewController) -> CGFloat {
        var resolved: CGFloat = 0
        let sysMin = controller.systemMinimumLayoutMargins
        if sysMin.leading > 0.5, sysMin.trailing < sysMin.leading - 0.5 {
            resolved = max(resolved, sysMin.leading)
        }
        for child in controller.children {
            resolved = max(resolved, symmetricHorizontalSystemMarginWhenTrailingCollapsed(in: child))
        }
        return resolved
    }

    /// iOS 27.1 的 UINavigationController 在 Duo 竖栏重叠区会把 systemMinimumLayoutMargins.trailing 置为 0，
    /// 导致底层 UICollectionViewCompositionalLayout（SwiftUI List(.insetGrouped) / Form）左缩 16pt、右缩 0pt。
    /// 为受影响的纵向 Compositional UICollectionView 设置 top/bottom=0 的常量对称 directionalLayoutMargins，
    /// 使右侧 section 边距恢复为 max(sysMin.trailing, directionalLayoutMargins.trailing) == 16pt，且不产生横向滚动。
    private static func applyCompositionalListSymmetricHorizontalMargins(
        in rootView: UIView?,
        horizontalMargin: CGFloat
    ) {
        guard let rootView else { return }
        if let collectionView = rootView as? UICollectionView,
           collectionView.collectionViewLayout is UICollectionViewCompositionalLayout,
           !collectionView.alwaysBounceHorizontal
        {
            if horizontalMargin > 0.5 {
                compensatedCollectionViews.setObject(NSNumber(value: Double(horizontalMargin)), forKey: collectionView)
                let safeLeft = collectionView.insetsLayoutMarginsFromSafeArea ? collectionView.safeAreaInsets.left : 0
                let safeRight = collectionView.insetsLayoutMarginsFromSafeArea ? collectionView.safeAreaInsets.right : 0
                let currentLeftWithoutSafe = collectionView.layoutMargins.left - safeLeft
                let currentRightWithoutSafe = collectionView.layoutMargins.right - safeRight
                if abs(currentLeftWithoutSafe - horizontalMargin) > 0.5
                    || abs(currentRightWithoutSafe - horizontalMargin) > 0.5
                {
                    collectionView.directionalLayoutMargins = NSDirectionalEdgeInsets(
                        top: 0,
                        leading: horizontalMargin,
                        bottom: 0,
                        trailing: horizontalMargin
                    )
                    collectionView.collectionViewLayout.invalidateLayout()
                }
            } else if compensatedCollectionViews.object(forKey: collectionView) != nil {
                compensatedCollectionViews.removeObject(forKey: collectionView)
                let safeLeft = collectionView.insetsLayoutMarginsFromSafeArea ? collectionView.safeAreaInsets.left : 0
                let safeRight = collectionView.insetsLayoutMarginsFromSafeArea ? collectionView.safeAreaInsets.right : 0
                let currentLeftWithoutSafe = collectionView.layoutMargins.left - safeLeft
                let currentRightWithoutSafe = collectionView.layoutMargins.right - safeRight
                if abs(currentLeftWithoutSafe) > 0.5 || abs(currentRightWithoutSafe) > 0.5 {
                    collectionView.directionalLayoutMargins = .zero
                    collectionView.collectionViewLayout.invalidateLayout()
                }
            }
            return
        }
        for subview in rootView.subviews {
            applyCompositionalListSymmetricHorizontalMargins(in: subview, horizontalMargin: horizontalMargin)
        }
    }

    private static func applySymmetricConstantHorizontalMarginsIfNeeded(
        in controller: UIViewController,
        active: Bool
    ) {
        if controller.isViewLoaded, let view = controller.view {
            let sysMin = controller.systemMinimumLayoutMargins
            if active, sysMin.leading > 0.5, sysMin.trailing < sysMin.leading - 0.5 {
                let expected = NSDirectionalEdgeInsets(
                    top: 0,
                    leading: sysMin.leading,
                    bottom: 0,
                    trailing: sysMin.leading
                )
                let currentRightWithoutSafe = view.layoutMargins.right - (view.insetsLayoutMarginsFromSafeArea ? view.safeAreaInsets.right : 0)
                if abs(currentRightWithoutSafe - sysMin.leading) > 0.5 {
                    view.directionalLayoutMargins = expected
                }
            }
        }
        for child in controller.children {
            applySymmetricConstantHorizontalMarginsIfNeeded(in: child, active: active)
        }
    }
}

struct AppDuoSheetNeutralizerTrigger: UIViewControllerRepresentable {
    func makeUIViewController(context _: Context) -> Controller { Controller() }
    func updateUIViewController(_ uiViewController: Controller, context _: Context) {
        uiViewController.neutralizeIfNeeded()
    }
    static func dismantleUIViewController(_ uiViewController: Controller, coordinator _: ()) {
        uiViewController.tearDownObservations()
    }

    final class Controller: UIViewController {
        private var isNeutralizing = false
        private var installedContainerObserverView: ObserverView?
        private weak var observedPresentedView: UIView?
        private var presentedBoundsObservation: NSKeyValueObservation?

        private final class ObserverView: UIView {
            var onLayoutOrSafeAreaChange: (() -> Void)?

            override func layoutSubviews() {
                super.layoutSubviews()
                onLayoutOrSafeAreaChange?()
            }

            override func safeAreaInsetsDidChange() {
                super.safeAreaInsetsDidChange()
                onLayoutOrSafeAreaChange?()
            }
        }

        func tearDownObservations() {
            presentedBoundsObservation?.invalidate()
            presentedBoundsObservation = nil
            observedPresentedView = nil
            installedContainerObserverView?.onLayoutOrSafeAreaChange = nil
            installedContainerObserverView?.removeFromSuperview()
            installedContainerObserverView = nil
        }

        override func loadView() {
            let v = UIView(frame: .zero)
            v.backgroundColor = .clear
            v.isUserInteractionEnabled = false
            self.view = v
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent != nil {
                neutralizeIfNeeded()
                DispatchQueue.main.async { [weak self] in
                    self?.neutralizeIfNeeded()
                }
            }
        }

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            neutralizeIfNeeded()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            neutralizeIfNeeded()
            DispatchQueue.main.async { [weak self] in
                self?.neutralizeIfNeeded()
            }
        }

        override func viewSafeAreaInsetsDidChange() {
            super.viewSafeAreaInsetsDidChange()
            neutralizeIfNeeded()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            neutralizeIfNeeded()
        }

        func neutralizeIfNeeded() {
            guard !isNeutralizing else { return }
            guard let presentedVC = appEnclosingPresentedSheetController(),
                  let sheet = presentedVC.sheetPresentationController
            else { return }
            isNeutralizing = true
            defer { isNeutralizing = false }
            installObserversIfNeeded(sheet: sheet)
            let window = presentedVC.view.window ?? view.window
            guard let window else { return }
            let isDuo = AdaptiveLayoutPolicy.isDuoDisplay(
                containerSize: window.bounds.size,
                userInterfaceIdiom: window.traitCollection.userInterfaceIdiom
            )
            guard isDuo else { return }
            AppDuoSheetTrailingSafeAreaNeutralizer.neutralize(
                presentedVC: presentedVC,
                window: window,
                containerView: sheet.containerView
            )
        }

        private func installObserversIfNeeded(sheet: UISheetPresentationController) {
            if let containerView = sheet.containerView,
               installedContainerObserverView?.superview !== containerView
            {
                installedContainerObserverView?.onLayoutOrSafeAreaChange = nil
                installedContainerObserverView?.removeFromSuperview()
                let observer = ObserverView(frame: containerView.bounds)
                observer.backgroundColor = .clear
                observer.isUserInteractionEnabled = false
                observer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                observer.onLayoutOrSafeAreaChange = { [weak self] in
                    self?.neutralizeIfNeeded()
                }
                installedContainerObserverView = observer
                containerView.insertSubview(observer, at: 0)
            }
            if let presentedView = sheet.presentedView,
               observedPresentedView !== presentedView
            {
                presentedBoundsObservation?.invalidate()
                observedPresentedView = presentedView
                presentedBoundsObservation = presentedView.observe(\.bounds, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        self?.neutralizeIfNeeded()
                    }
                }
            }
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

private enum AppSplitColumnSheetEdgePlacement: Equatable {
    case leading
    case trailing
}

private struct AppSplitCommentsSheetConfigurator: UIViewControllerRepresentable {
    var placement: AppSplitColumnSheetEdgePlacement = .trailing
    let columnWidth: CGFloat
    let targetWidth: CGFloat
    let targetHeight: CGFloat?
    var locksFullColumnHeightWhenTargetNil = true
    weak var anchorView: UIView?

    func makeUIViewController(context _: Context) -> Controller {
        Controller(
            placement: placement,
            columnWidth: columnWidth,
            targetWidth: targetWidth,
            targetHeight: targetHeight,
            locksFullColumnHeightWhenTargetNil: locksFullColumnHeightWhenTargetNil,
            anchorView: anchorView
        )
    }

    func updateUIViewController(_ uiViewController: Controller, context _: Context) {
        uiViewController.placement = placement
        uiViewController.columnWidth = columnWidth
        uiViewController.targetWidth = targetWidth
        uiViewController.targetHeight = targetHeight
        uiViewController.locksFullColumnHeightWhenTargetNil = locksFullColumnHeightWhenTargetNil
        uiViewController.anchorView = anchorView
        uiViewController.applySplitCommentsSheetLayoutIfNeeded()
    }

    static func dismantleUIViewController(_ uiViewController: Controller, coordinator _: ()) {
        uiViewController.tearDownObservations()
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

        var placement: AppSplitColumnSheetEdgePlacement
        var columnWidth: CGFloat
        var targetWidth: CGFloat
        var targetHeight: CGFloat?
        var locksFullColumnHeightWhenTargetNil: Bool
        weak var anchorView: UIView?
        private weak var installedObserverView: ObserverView?
        private weak var installedContainerObserverView: ObserverView?
        private weak var observedPresentedView: UIView?
        private var presentedCenterObservation: NSKeyValueObservation?
        private var presentedBoundsObservation: NSKeyValueObservation?
        private var isAligningPresentedCenter = false

        init(
            placement: AppSplitColumnSheetEdgePlacement,
            columnWidth: CGFloat,
            targetWidth: CGFloat,
            targetHeight: CGFloat?,
            locksFullColumnHeightWhenTargetNil: Bool,
            anchorView: UIView?
        ) {
            self.placement = placement
            self.columnWidth = columnWidth
            self.targetWidth = targetWidth
            self.targetHeight = targetHeight
            self.locksFullColumnHeightWhenTargetNil = locksFullColumnHeightWhenTargetNil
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
            DispatchQueue.main.async { [weak self] in
                self?.applySplitCommentsSheetLayoutIfNeeded()
            }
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
            let resolvedHeight: CGFloat? = {
                if let targetHeight, targetHeight.isFinite, targetHeight > 0 {
                    return targetHeight.rounded()
                }
                guard locksFullColumnHeightWhenTargetNil else {
                    return nil
                }
                let containerHeight = sheet.containerView?.bounds.height
                    ?? presentedVC.viewIfLoaded?.window?.bounds.height
                    ?? 0
                return containerHeight > 200 ? (containerHeight - 16).rounded() : nil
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
            if locksFullColumnHeightWhenTargetNil || sheet.detents.count <= 1 {
                let targetUndimmedID = sheet.detents.last?.identifier ?? .large
                if sheet.largestUndimmedDetentIdentifier != targetUndimmedID {
                    sheet.largestUndimmedDetentIdentifier = targetUndimmedID
                }
            }
            #if compiler(>=6.4)
                if #available(iOS 27.0, *) {
                    if sheet.sourceView != nil {
                        sheet.sourceView = nil
                    }
                    let desiredPlacement: UISheetPresentationController.Placement =
                        placement == .leading ? .leading : .trailing
                    if sheet.preferredPlacement != desiredPlacement {
                        sheet.preferredPlacement = desiredPlacement
                    }
                } else if let anchorView, anchorView.window != nil, sheet.sourceView !== anchorView {
                    sheet.sourceView = anchorView
                }
            #else
                if let anchorView, anchorView.window != nil, sheet.sourceView !== anchorView {
                    sheet.sourceView = anchorView
                }
            #endif
            if let resolvedHeight, resolvedHeight > 0 {
                if abs(presentedVC.preferredContentSize.width - clampedWidth) > 0.5
                    || abs(presentedVC.preferredContentSize.height - resolvedHeight) > 0.5
                {
                    presentedVC.preferredContentSize = CGSize(width: clampedWidth, height: resolvedHeight)
                }
            } else if abs(presentedVC.preferredContentSize.width - clampedWidth) > 0.5 {
                presentedVC.preferredContentSize = CGSize(width: clampedWidth, height: 0)
            }
            installSheetAlignmentObserversIfNeeded(sheet: sheet)
            alignPresentedSheetHorizontallyIfNeeded(sheet: sheet)
            if placement == .trailing {
                AppDuoSheetTrailingSafeAreaNeutralizer.neutralize(
                    presentedVC: presentedVC,
                    window: presentedVC.view.window ?? view.window,
                    containerView: sheet.containerView
                )
            }
        }

        func tearDownObservations() {
            presentedCenterObservation?.invalidate()
            presentedCenterObservation = nil
            presentedBoundsObservation?.invalidate()
            presentedBoundsObservation = nil
            observedPresentedView = nil
            installedObserverView?.removeFromSuperview()
            installedObserverView = nil
            installedContainerObserverView?.removeFromSuperview()
            installedContainerObserverView = nil
        }

        private func installSheetAlignmentObserversIfNeeded(sheet: UISheetPresentationController) {
            if let containerView = sheet.containerView,
               installedContainerObserverView?.superview !== containerView
            {
                installedContainerObserverView?.onLayoutOrSafeAreaChange = nil
                installedContainerObserverView?.removeFromSuperview()
                let containerObserver = ObserverView(frame: containerView.bounds)
                containerObserver.backgroundColor = .clear
                containerObserver.isUserInteractionEnabled = false
                containerObserver.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                containerObserver.onLayoutOrSafeAreaChange = { [weak self] in
                    guard let self else { return }
                    if self.placement == .trailing,
                       let presentedVC = self.enclosingSheetPresentedController()
                    {
                        AppDuoSheetTrailingSafeAreaNeutralizer.neutralize(
                            presentedVC: presentedVC,
                            window: presentedVC.view.window ?? self.view.window,
                            containerView: presentedVC.sheetPresentationController?.containerView
                        )
                    }
                    self.alignPresentedSheetHorizontallyIfNeeded()
                }
                installedContainerObserverView = containerObserver
                containerView.insertSubview(containerObserver, at: 0)
            }

            if let presentedView = sheet.presentedView,
               observedPresentedView !== presentedView
            {
                presentedCenterObservation?.invalidate()
                presentedBoundsObservation?.invalidate()
                observedPresentedView = presentedView
                presentedCenterObservation = presentedView.observe(\.center, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        self?.alignPresentedSheetHorizontallyIfNeeded()
                    }
                }
                presentedBoundsObservation = presentedView.observe(\.bounds, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        self?.alignPresentedSheetHorizontallyIfNeeded()
                    }
                }
            }
        }

        private func alignPresentedSheetHorizontallyIfNeeded(sheet explicitSheet: UISheetPresentationController? = nil) {
            guard !isAligningPresentedCenter else { return }
            guard let sheet = explicitSheet ?? enclosingSheetPresentedController()?.sheetPresentationController,
                  let containerView = sheet.containerView,
                  let presentedView = sheet.presentedView
            else {
                return
            }
            let anchorRect: CGRect? = {
                guard placement == .trailing,
                      let anchorView,
                      anchorView.window != nil,
                      anchorView.window === containerView.window,
                      !anchorView.isHidden,
                      anchorView.bounds.width >= 260
                else {
                    return nil
                }
                return anchorView.convert(anchorView.bounds, to: containerView)
            }()
            guard let desiredCenterX = AppSheetSizingPolicy.splitColumnSheetCenterX(
                containerBounds: containerView.bounds,
                columnWidth: columnWidth,
                presentedWidth: presentedView.bounds.width,
                isLeading: placement == .leading,
                anchorFrameInContainer: anchorRect
            ) else {
                return
            }
            guard abs(presentedView.center.x - desiredCenterX) > 0.5 else {
                return
            }
            isAligningPresentedCenter = true
            defer { isAligningPresentedCenter = false }
            presentedView.center = CGPoint(x: desiredCenterX, y: presentedView.center.y)
            if placement == .trailing, let presentedVC = enclosingSheetPresentedController() {
                AppDuoSheetTrailingSafeAreaNeutralizer.neutralize(
                    presentedVC: presentedVC,
                    window: presentedVC.view.window ?? view.window,
                    containerView: containerView
                )
            }
        }

        private func installObserverIfNeeded(on presentedVC: UIViewController) {
            if let sheet = presentedVC.sheetPresentationController {
                installSheetAlignmentObserversIfNeeded(sheet: sheet)
            }
        }

        private func enclosingSheetPresentedController() -> UIViewController? {
            appEnclosingPresentedSheetController()
        }
    }
}

struct AppSplitCommentsSheetPresentationModifier: ViewModifier {
    let columnWidth: CGFloat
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
                    columnWidth: columnWidth,
                    targetWidth: targetWidth,
                    targetHeight: targetHeight,
                    anchorView: anchorView
                )
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
            }
        #if compiler(>=6.4)
            if #available(iOS 27.0, *) {
                configured.presentationPlacement(.trailing)
            } else {
                configured
            }
        #else
            configured
        #endif
    }
}

struct AppSplitPlayerSheetPresentationModifier: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let context: AppVideoSheetContext
    let kind: AppSheetPresentationKind
    let selectionItemCount: Int?
    @State private var selectedDetent: PresentationDetent?

    @ViewBuilder
    func body(content: Content) -> some View {
        let spec = AppSheetSizingPolicy.splitPlayerSheetSpec(
            context: context,
            kind: kind,
            selectionItemCount: selectionItemCount,
            isAccessibilityDynamicType: dynamicTypeSize.isAccessibilitySize
        )
        let selectionBinding = Binding<PresentationDetent>(
            get: {
                if let selectedDetent, spec.detents.contains(selectedDetent) {
                    return selectedDetent
                }
                return spec.restingDetent
            },
            set: { newValue in
                selectedDetent = newValue
            }
        )
        let configured = content
            .environment(\.usesSplitCommentsTopBarChrome, true)
            .environment(\.isSplitPlayerSelectionSheet, selectionItemCount != nil)
            .environment(\.isSplitPlayerTwoColumnGridEnabled, spec.usesTwoColumnGrid)
            .presentationDetents(spec.detents, selection: selectionBinding)
            .presentationDragIndicator(.visible)
            .presentationContentInteraction(.scrolls)
            .presentationBackgroundInteraction(.enabled)
            .presentationSizing(
                AppSplitCommentsSheetPresentationSizing(
                    targetWidth: spec.targetWidth,
                    targetHeight: nil
                )
            )
            .background {
                AppSplitCommentsSheetConfigurator(
                    placement: .leading,
                    columnWidth: context.resolvedSplitPlayerColumnWidth,
                    targetWidth: spec.targetWidth,
                    targetHeight: nil,
                    locksFullColumnHeightWhenTargetNil: false,
                    anchorView: nil
                )
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
            }
            .onAppear {
                selectedDetent = spec.restingDetent
            }
        #if compiler(>=6.4)
            if #available(iOS 27.0, *) {
                configured.presentationPlacement(.leading)
            } else {
                configured
            }
        #else
            configured
        #endif
    }
}

struct AppFullWidthSheetPresentationModifier: ViewModifier {
    let fallbackWidth: CGFloat?
    var maxAllowedHeight: CGFloat? = nil

    func body(content: Content) -> some View {
        content
            .presentationSizing(AppFullWidthSheetPresentationSizing(fallbackWidth: fallbackWidth))
            .background {
                AppFullWidthSheetConfigurator(maxAllowedHeight: maxAllowedHeight)
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
    }
}

struct AppStackedBelowVideoSheetPresentationModifier: ViewModifier {
    let spec: AppStackedBelowVideoSheetSpec
    let allowBackgroundInteraction: Bool
    let fallbackWidth: CGFloat?
    let usesCompactTopBarChrome: Bool
    @StateObject private var selectionBox = AppManagedSheetDetentSelectionBox()

    func body(content: Content) -> some View {
        let selectionBinding = Binding<PresentationDetent>(
            get: {
                if let selectedDetent = selectionBox.selectedDetent, spec.detents.contains(selectedDetent) {
                    return selectedDetent
                }
                return spec.initialDetent
            },
            set: { newValue in
                selectionBox.selectedDetent = newValue
            }
        )
        content
            .environment(\.usesSplitCommentsTopBarChrome, usesCompactTopBarChrome)
            .environment(\.appManagedStackedBelowVideoSheetSpec, spec)
            .environment(\.appManagedStackedBelowVideoSelectionBox, selectionBox)
            .presentationDetents(spec.detents, selection: selectionBinding)
            .presentationDragIndicator(.visible)
            .presentationContentInteraction(.scrolls)
            .appFullWidthSheetPresentation(fallbackWidth: fallbackWidth, maxAllowedHeight: spec.maxHeight)
            .modifier(
                AppSheetBackgroundInteractionModifier(
                    enabled: allowBackgroundInteraction,
                    availableDetents: spec.detents,
                    upThroughDetent: spec.maxDetent
                )
            )
            .onAppear {
                selectionBox.selectedDetent = spec.initialDetent
            }
            .onChange(of: spec) { _, nextSpec in
                selectionBox.selectedDetent = nextSpec.initialDetent
            }
    }
}
