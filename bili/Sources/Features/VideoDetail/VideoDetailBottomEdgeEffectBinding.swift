import UIKit

/// Own only our interaction; leave the system toolbar and scroll geometry intact.
@MainActor
final class VideoDetailBottomEdgeEffectBinding {
    private var interaction: UIScrollEdgeElementContainerInteraction?
    private weak var scrollView: UIScrollView?
    private var originalStyle: UIScrollEdgeEffect.Style?
    private var originalHidden = false

    /// 沿响应链向上找带工具栏的导航控制器（外壳各滚动容器共用）。
    static func toolbarTarget(from view: UIView) -> (navigation: UINavigationController, toolbar: UIToolbar)? {
        var responder: UIResponder? = view
        while let current = responder {
            if let controller = current as? UIViewController,
               let navigation = controller.navigationController {
                let toolbar = navigation.toolbar
                if !navigation.isToolbarHidden, let toolbar, toolbar.isHidden == false {
                    return (navigation: navigation, toolbar: toolbar)
                }
                return nil
            }
            responder = current.next
        }
        return nil
    }

    var isBoundToVisibleContainer: Bool {
        guard let view = interaction?.view,
              let scrollView
        else { return false }
        return view.window != nil
            && !view.isHidden
            && scrollView.bottomEdgeEffect.style == .soft
            && !scrollView.bottomEdgeEffect.isHidden
    }

    func update(scrollView: UIScrollView, container: UIView?, enabled: Bool, isActiveContent: Bool = true) {
        guard enabled, let container else {
            detach()
            return
        }
        if self.scrollView !== scrollView {
            detach()
            self.scrollView = scrollView
            originalStyle = scrollView.bottomEdgeEffect.style
            originalHidden = scrollView.bottomEdgeEffect.isHidden
        }
        // Both pages remain visible during the crossfade. Keep their setting-driven
        // style until blur is disabled; only transfer the toolbar interaction.
        if scrollView.bottomEdgeEffect.style != .soft {
            scrollView.bottomEdgeEffect.style = .soft
        }
        if scrollView.bottomEdgeEffect.isHidden {
            scrollView.bottomEdgeEffect.isHidden = false
        }
        guard isActiveContent else {
            detachInteraction()
            return
        }
        if interaction?.view === container { return }
        detachInteraction()
        let interaction = UIScrollEdgeElementContainerInteraction()
        interaction.scrollView = scrollView
        interaction.edge = .bottom
        container.addInteraction(interaction)
        self.interaction = interaction
    }

    func detach() {
        detachInteraction()
        if let scrollView, let originalStyle {
            scrollView.bottomEdgeEffect.style = originalStyle
            scrollView.bottomEdgeEffect.isHidden = originalHidden
        }
        scrollView = nil
        originalStyle = nil
    }

    private func detachInteraction() {
        if let interaction {
            interaction.view?.removeInteraction(interaction)
            interaction.scrollView = nil
        }
        interaction = nil
    }
}

/// 暂停收起态将活跃内容滚动容器的 `.top` 边缘绑定到系统 `UINavigationBar`，
/// 启用 iOS 26/27 系统原生 `.hard` 边缘效果（硬截断磨砂 + 分割线）。
@MainActor
final class VideoDetailTopEdgeEffectBinding {
    private var interaction: UIScrollEdgeElementContainerInteraction?
    private weak var scrollView: UIScrollView?

    static func navigationBarTarget(from view: UIView) -> UINavigationBar? {
        var responder: UIResponder? = view
        while let current = responder {
            if let controller = current as? UIViewController,
               let navigation = controller.navigationController {
                let bar = navigation.navigationBar
                if !navigation.isNavigationBarHidden, !bar.isHidden {
                    return bar
                }
                return nil
            }
            responder = current.next
        }
        return nil
    }

    func update(
        scrollView: UIScrollView,
        navigationBar: UINavigationBar?,
        enabled: Bool,
        isActiveContent: Bool
    ) {
        if self.scrollView !== scrollView {
            detach()
            self.scrollView = scrollView
        }
        guard enabled else {
            detachInteraction()
            if !scrollView.topEdgeEffect.isHidden {
                scrollView.topEdgeEffect.isHidden = true
            }
            return
        }
        if scrollView.topEdgeEffect.style != .hard {
            scrollView.topEdgeEffect.style = .hard
        }
        if scrollView.topEdgeEffect.isHidden {
            scrollView.topEdgeEffect.isHidden = false
        }
        guard isActiveContent, let navigationBar else {
            detachInteraction()
            return
        }
        if interaction?.view === navigationBar, interaction?.scrollView === scrollView {
            return
        }
        detachInteraction()
        let interaction = UIScrollEdgeElementContainerInteraction()
        interaction.scrollView = scrollView
        interaction.edge = .top
        navigationBar.addInteraction(interaction)
        self.interaction = interaction
    }

    func detach() {
        detachInteraction()
        if let scrollView, !scrollView.topEdgeEffect.isHidden {
            scrollView.topEdgeEffect.isHidden = true
        }
        scrollView = nil
    }

    private func detachInteraction() {
        if let interaction {
            interaction.view?.removeInteraction(interaction)
            interaction.scrollView = nil
        }
        interaction = nil
    }
}

@MainActor
final class VideoDetailEdgeEffectScrollView: UIScrollView {
    private let edgeBinding = VideoDetailBottomEdgeEffectBinding()
    private var bottomEdgeBlurEnabled = false
    private var isActiveContent = false
    private var lastLayoutBoundsSize: CGSize = .zero

    func configureBottomEdgeEffect(enabled: Bool, isActiveContent: Bool) {
        let changed = bottomEdgeBlurEnabled != enabled || self.isActiveContent != isActiveContent
        bottomEdgeBlurEnabled = enabled
        self.isActiveContent = isActiveContent
        if changed || (enabled && isActiveContent && !edgeBinding.isBoundToVisibleContainer) {
            updateBottomEdgeBinding()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateBottomEdgeBinding()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let sizeChanged = bounds.size != lastLayoutBoundsSize
        if sizeChanged {
            lastLayoutBoundsSize = bounds.size
        }
        let needsBind = bottomEdgeBlurEnabled && isActiveContent && !edgeBinding.isBoundToVisibleContainer
        if sizeChanged || needsBind {
            updateBottomEdgeBinding()
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer,
           !VideoDetailContentSheetPolicy.shouldBeginVerticalPan(
               velocity: panGestureRecognizer.velocity(in: self),
               translation: panGestureRecognizer.translation(in: self)
           ) {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    private func updateBottomEdgeBinding() {
        guard bottomEdgeBlurEnabled, window != nil,
              let target = VideoDetailBottomEdgeEffectBinding.toolbarTarget(from: self)
        else {
            edgeBinding.detach()
            return
        }
        edgeBinding.update(
            scrollView: self,
            container: target.toolbar,
            enabled: true,
            isActiveContent: isActiveContent
        )
    }
}
