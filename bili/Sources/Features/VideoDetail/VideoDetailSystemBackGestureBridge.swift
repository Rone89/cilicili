import SwiftUI
import UIKit

struct VideoDetailSystemBackGestureBridge: UIViewControllerRepresentable {
    let onNavigationGestureBegan: (() -> Void)?
    let allowsSingleControllerNavigation, preservesSystemGestureDelegates: Bool
    init(
        onNavigationGestureBegan: (() -> Void)?, allowsSingleControllerNavigation: Bool = false,
        preservesSystemGestureDelegates: Bool = false
    ) {
        self.onNavigationGestureBegan = onNavigationGestureBegan
        self.allowsSingleControllerNavigation = allowsSingleControllerNavigation
        self.preservesSystemGestureDelegates = preservesSystemGestureDelegates
    }
    func makeUIViewController(context _: Context) -> Controller {
        Controller(
            onNavigationGestureBegan: onNavigationGestureBegan,
            allowsSingleControllerNavigation: allowsSingleControllerNavigation,
            preservesSystemGestureDelegates: preservesSystemGestureDelegates)
    }
    func updateUIViewController(_ uiViewController: Controller, context _: Context) {
        uiViewController.onNavigationGestureBegan = onNavigationGestureBegan
        uiViewController.allowsSingleControllerNavigation = allowsSingleControllerNavigation
        uiViewController.preservesSystemGestureDelegates = preservesSystemGestureDelegates
        if onNavigationGestureBegan == nil {
            uiViewController.detachFromSystemBackGestures()
        } else {
            uiViewController.restoreSystemBackGestures()
        }
    }
    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        var configuredContentPopID: ObjectIdentifier?
        var configuredScrollPanIDs = Set<ObjectIdentifier>()
        weak var attachedNavigationController: UINavigationController?
        var onNavigationGestureBegan: (() -> Void)?
        var allowsSingleControllerNavigation, preservesSystemGestureDelegates: Bool
        init(
            onNavigationGestureBegan: (() -> Void)?, allowsSingleControllerNavigation: Bool,
            preservesSystemGestureDelegates: Bool
        ) {
            self.onNavigationGestureBegan = onNavigationGestureBegan
            self.allowsSingleControllerNavigation = allowsSingleControllerNavigation
            self.preservesSystemGestureDelegates = preservesSystemGestureDelegates
            super.init(nibName: nil, bundle: nil)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func loadView() { view = ClearPassthroughView() }
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent == nil {
                detachFromSystemBackGestures()
                onNavigationGestureBegan = nil
            } else {
                DispatchQueue.main.async { [weak self] in
                    if let self, self.parent != nil { self.restoreSystemBackGestures() }
                }
            }
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            restoreSystemBackGestures()
        }
        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            if !preservesSystemGestureDelegates { restoreSystemBackGestures() }
        }
        func scrollViews(in rootView: UIView) -> [UIScrollView] {
            var result = [UIScrollView]()
            var stack = rootView.subviews
            while let view = stack.popLast() {
                if let scrollView = view as? UIScrollView { result.append(scrollView) }
                stack.append(contentsOf: view.subviews)
            }
            return result
        }
        func enclosingNavigationController() -> UINavigationController? {
            if let navigationController { return navigationController }
            var current = parent
            while let viewController = current {
                if let nav = viewController as? UINavigationController { return nav }
                if let nav = viewController.navigationController { return nav }
                current = viewController.parent
            }
            var responder: UIResponder? = view
            while let current = responder {
                if let vc = current as? UIViewController, let nav = vc.navigationController { return nav }
                responder = current.next
            }
            return nil
        }
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let nav = attachedNavigationController ?? enclosingNavigationController(),
                allowsSingleControllerNavigation || nav.viewControllers.count > 1, nav.transitionCoordinator == nil
            else { return false }
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: nav.view)
            guard velocity.x > 0 && abs(velocity.x) > abs(velocity.y) else { return false }
            onNavigationGestureBegan?()
            return true
        }
        func restoreSystemBackGestures() {
            guard parent != nil, let nav = enclosingNavigationController() else { return }
            attachedNavigationController = nav
            if !preservesSystemGestureDelegates, let pop = nav.interactivePopGestureRecognizer {
                pop.isEnabled = true
                pop.delegate = self
            }
            guard let contentPop = nav.interactiveContentPopGestureRecognizer else { return }
            if !preservesSystemGestureDelegates {
                contentPop.isEnabled = true
                contentPop.delegate = self
            }
            prioritizeSystemContentPopGesture(contentPop, in: nav.view)
        }
        func prioritizeSystemContentPopGesture(_ contentPopGesture: UIGestureRecognizer, in rootView: UIView) {
            let contentPopID = ObjectIdentifier(contentPopGesture)
            if configuredContentPopID != contentPopID {
                configuredContentPopID = contentPopID
                configuredScrollPanIDs.removeAll()
            }
            for scrollView in scrollViews(in: rootView) {
                let pan = scrollView.panGestureRecognizer
                if configuredScrollPanIDs.insert(ObjectIdentifier(pan)).inserted {
                    pan.require(toFail: contentPopGesture)
                }
            }
        }
        func detachFromSystemBackGestures() {
            guard let nav = attachedNavigationController else { return }
            if nav.interactivePopGestureRecognizer?.delegate === self {
                nav.interactivePopGestureRecognizer?.delegate = nil
            }
            if nav.interactiveContentPopGestureRecognizer?.delegate === self {
                nav.interactiveContentPopGestureRecognizer?.delegate = nil
            }
            attachedNavigationController = nil
            configuredContentPopID = nil
            configuredScrollPanIDs.removeAll()
        }
    }
}

final class ClearPassthroughView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
