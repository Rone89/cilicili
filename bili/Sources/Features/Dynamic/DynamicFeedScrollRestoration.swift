import SwiftUI

struct DynamicFeedScrollRestoration: ViewModifier {
    let viewModel: DynamicViewModel
    let canRefresh: Bool
    var isRefreshing: Bool = false
    var titleState: FeedChromeTitleState? = nil
    let refresh: () -> Void
    @Environment(\.rootTabScrollRequest) private var rootTabScrollRequest
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition()
    @State private var samples = DynamicFeedScrollState()

    @ViewBuilder
    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: DynamicTitleScrollSample.self) { geometry in
                DynamicTitleScrollSample(
                    sum: geometry.contentOffset.y + geometry.contentInsets.top,
                    insetsTop: geometry.contentInsets.top
                )
            } action: { _, sample in
                samples.update(max(0, sample.sum), for: viewModel)
                titleState?.update(
                    scrollSum: sample.sum,
                    insetsTop: sample.insetsTop,
                    isRefreshing: isRefreshing
                )
            }
            .onChange(of: ObjectIdentifier(viewModel)) { _, _ in
                restorePosition()
            }
            .onAppear { restorePosition() }
            .onDisappear { samples.save() }
            .onChange(of: rootTabScrollRequest) { _, request in
                guard request != nil else { return }
                if samples.isAtTop(of: viewModel) {
                    if canRefresh { refresh() }
                } else {
                    // Restoration and tab reselection share one scroll binding.
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.34)) {
                        position.scrollTo(edge: .top)
                    }
                }
            }
    }

    private func restorePosition() {
        let offset = samples.activate(viewModel)
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { position.scrollTo(y: offset) }
    }
}

/// Samples do not publish scroll ticks; switching models saves only the outgoing
/// feed's offset while reusing the same ScrollView and its edge-effect host.
@MainActor
final class DynamicFeedScrollState {
    private weak var model: DynamicViewModel?
    private var current: CGFloat = 0

    func isAtTop(of source: DynamicViewModel) -> Bool {
        model === source && current <= 0.5
    }

    func activate(_ next: DynamicViewModel) -> CGFloat {
        if model !== next {
            save()
            model = next
            current = next.savedScrollOffset
        }
        return current
    }

    func update(_ offset: CGFloat, for source: DynamicViewModel) {
        guard model === source else { return }
        current = max(0, offset)
    }

    func save() {
        model?.savedScrollOffset = current
    }
}

private struct DynamicTitleScrollSample: Equatable {
    let sum: CGFloat
    let insetsTop: CGFloat
}
