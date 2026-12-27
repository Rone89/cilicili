import SwiftUI
import UIKit

nonisolated enum NativePullRefreshSensitivity: String, CaseIterable, Identifiable, Sendable {
    case systemDefault
    case sensitive
    case ultraSensitive

    static let defaultValue: Self = .systemDefault

    var id: String { rawValue }

    var title: String {
        switch self {
        case .systemDefault: "系统默认"
        case .sensitive: "灵敏"
        case .ultraSensitive: "极敏"
        }
    }

    /// Custom pull-down trigger depth in points; `nil` delegates completely to UIKit's built-in threshold.
    var triggerDistance: CGFloat? {
        switch self {
        case .systemDefault: nil
        case .sensitive: 72
        case .ultraSensitive: 52
        }
    }

    static let settingsInfo =
        "保留系统原生下拉刷新样式，调高灵敏度可缩短首页、动态、每日必看、直播与 UP 主空间等页面的顶部下拉触发距离。"
}

extension EnvironmentValues {
    @Entry var nativePullRefreshSensitivity: NativePullRefreshSensitivity = .defaultValue
}

nonisolated struct NativePullRefreshTriggerState: Equatable, Sendable {
    static let resetPullDistanceTolerance: CGFloat = 4

    private(set) var hasTriggeredInCurrentDrag = false

    mutating func evaluate(
        pullDistance: CGFloat,
        isDragging: Bool,
        isRefreshing: Bool,
        sensitivity: NativePullRefreshSensitivity
    ) -> Bool {
        if !isDragging || pullDistance <= Self.resetPullDistanceTolerance {
            hasTriggeredInCurrentDrag = false
        }
        guard let threshold = sensitivity.triggerDistance,
            isDragging,
            !isRefreshing,
            !hasTriggeredInCurrentDrag,
            pullDistance.isFinite,
            pullDistance >= threshold
        else {
            return false
        }
        hasTriggeredInCurrentDrag = true
        return true
    }

    mutating func reset() {
        hasTriggeredInCurrentDrag = false
    }
}

extension View {
    func nativePullRefreshSensitivity() -> some View {
        modifier(NativePullRefreshSensitivityModifier())
    }
}

private struct NativePullRefreshSensitivityModifier: ViewModifier {
    @Environment(\.nativePullRefreshSensitivity) private var sensitivity

    func body(content: Content) -> some View {
        content.background {
            NativePullRefreshSensitivityObserverView(sensitivity: sensitivity)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct NativePullRefreshSensitivityObserverView: UIViewRepresentable {
    let sensitivity: NativePullRefreshSensitivity

    func makeCoordinator() -> NativePullRefreshScrollObserver {
        NativePullRefreshScrollObserver()
    }

    func makeUIView(context: Context) -> ObserverAnchorView {
        let view = ObserverAnchorView()
        view.isUserInteractionEnabled = false
        view.isHidden = true
        let coordinator = context.coordinator
        view.onWindowChange = { [weak coordinator] anchor in
            coordinator?.update(anchorView: anchor, sensitivity: coordinator?.sensitivity ?? .defaultValue)
        }
        return view
    }

    func updateUIView(_ view: ObserverAnchorView, context: Context) {
        context.coordinator.update(anchorView: view, sensitivity: sensitivity)
    }

    static func dismantleUIView(_ view: ObserverAnchorView, coordinator: NativePullRefreshScrollObserver) {
        view.onWindowChange = nil
        coordinator.detach()
    }
}

@MainActor private final class ObserverAnchorView: UIView {
    var onWindowChange: ((ObserverAnchorView) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onWindowChange?(self)
    }
}

@MainActor final class NativePullRefreshScrollObserver: NSObject {
    private(set) var sensitivity: NativePullRefreshSensitivity = .defaultValue
    private weak var observedScrollView: UIScrollView?
    private var offsetObservation: NSKeyValueObservation?
    private var attachTask: Task<Void, Never>?
    private var triggerState = NativePullRefreshTriggerState()

    func update(anchorView: UIView, sensitivity: NativePullRefreshSensitivity) {
        self.sensitivity = sensitivity
        guard sensitivity.triggerDistance != nil else {
            detach()
            return
        }
        if let observedScrollView, observedScrollView.window != nil, observedScrollView.refreshControl != nil {
            return
        }
        attach(from: anchorView)
    }

    func detach() {
        attachTask?.cancel()
        attachTask = nil
        offsetObservation?.invalidate()
        offsetObservation = nil
        if let scrollView = observedScrollView {
            scrollView.panGestureRecognizer.removeTarget(self, action: #selector(handlePanGesture(_:)))
        }
        observedScrollView = nil
        triggerState.reset()
    }

    private func attach(from anchorView: UIView) {
        attachTask?.cancel()
        if let scrollView = Self.findRefreshableScrollView(from: anchorView) {
            bind(to: scrollView)
            return
        }
        attachTask = Task { @MainActor [weak self, weak anchorView] in
            for _ in 0..<12 {
                try? await Task.sleep(for: .milliseconds(45))
                guard !Task.isCancelled, let self, let anchorView, self.sensitivity.triggerDistance != nil else {
                    return
                }
                if let scrollView = Self.findRefreshableScrollView(from: anchorView) {
                    self.bind(to: scrollView)
                    return
                }
            }
        }
    }

    private func bind(to scrollView: UIScrollView) {
        if observedScrollView === scrollView, offsetObservation != nil { return }
        detach()
        observedScrollView = scrollView
        scrollView.panGestureRecognizer.addTarget(self, action: #selector(handlePanGesture(_:)))
        offsetObservation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] scrollView, _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleContentOffsetChange(in: scrollView)
                }
            } else {
                DispatchQueue.main.async { [weak self, weak scrollView] in
                    guard let self, let scrollView else { return }
                    self.handleContentOffsetChange(in: scrollView)
                }
            }
        }
    }

    @objc private func handlePanGesture(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .ended, .cancelled, .failed:
            triggerState.reset()
        default:
            break
        }
    }

    private func handleContentOffsetChange(in scrollView: UIScrollView) {
        guard let refreshControl = scrollView.refreshControl else { return }
        let pullDistance = -(scrollView.contentOffset.y + scrollView.adjustedContentInset.top)
        let shouldTrigger = triggerState.evaluate(
            pullDistance: pullDistance,
            isDragging: scrollView.isDragging,
            isRefreshing: refreshControl.isRefreshing,
            sensitivity: sensitivity
        )
        guard shouldTrigger else { return }
        Haptics.light()
        refreshControl.beginRefreshing()
        refreshControl.sendActions(for: .valueChanged)
    }

    static func findRefreshableScrollView(from anchorView: UIView) -> UIScrollView? {
        var current = anchorView.superview
        while let view = current {
            if let scrollView = view as? UIScrollView, scrollView.refreshControl != nil {
                return scrollView
            }
            current = view.superview
        }

        let anchorRectInWindow = anchorView.window.map { anchorView.convert(anchorView.bounds, to: $0) }
        var container = anchorView.superview
        for _ in 0..<5 {
            guard let searchRoot = container else { break }
            let candidates = collectRefreshableScrollViews(in: searchRoot)
            if let matched = bestCandidate(from: candidates, anchorRectInWindow: anchorRectInWindow) {
                return matched
            }
            if searchRoot is UIWindow { break }
            container = searchRoot.superview
        }
        return nil
    }

    private static func collectRefreshableScrollViews(in root: UIView) -> [UIScrollView] {
        guard !root.isHidden else { return [] }
        var result: [UIScrollView] = []
        if let scrollView = root as? UIScrollView, scrollView.refreshControl != nil {
            result.append(scrollView)
        }
        for child in root.subviews {
            result.append(contentsOf: collectRefreshableScrollViews(in: child))
        }
        return result
    }

    private static func bestCandidate(
        from candidates: [UIScrollView],
        anchorRectInWindow: CGRect?
    ) -> UIScrollView? {
        guard !candidates.isEmpty else { return nil }
        if candidates.count == 1 { return candidates[0] }
        guard let anchorRectInWindow, !anchorRectInWindow.isNull else { return candidates.first }
        let anchorCenter = CGPoint(x: anchorRectInWindow.midX, y: anchorRectInWindow.midY)
        if let containing = candidates.first(where: { scrollView in
            guard let window = scrollView.window else { return false }
            let rect = scrollView.convert(scrollView.bounds, to: window)
            return rect.contains(anchorCenter) || rect.intersects(anchorRectInWindow)
        }) {
            return containing
        }
        return candidates.first
    }
}
