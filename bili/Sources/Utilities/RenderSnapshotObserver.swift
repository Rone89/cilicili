import Combine
import Foundation

/// Observes main-actor models. objectWillChange fires before mutation, so read the
/// snapshot on the next turn and combine synchronous changes into one comparison.
@MainActor final class RenderSnapshotObserver<Snapshot: Equatable> {
    private var lastSnapshot: Snapshot
    private var subscription: AnyCancellable?
    private(set) var pendingRefresh: Task<Void, Never>?

    init<Model: ObservableObject>(
        _ model: Model, delay: Duration = .zero,
        snapshot: @escaping @MainActor (Model) -> Snapshot,
        onChange: @escaping @MainActor (Model) -> Void
    ) where Model.ObjectWillChangePublisher == ObservableObjectPublisher {
        lastSnapshot = snapshot(model)
        subscription = model.objectWillChange.sink { [weak self, weak model] _ in
            guard let self, self.pendingRefresh == nil else { return }
            self.pendingRefresh = Task { @MainActor [weak self, weak model] in
                if delay > .zero { try? await Task.sleep(for: delay) }
                guard let self else { return }
                self.pendingRefresh = nil
                guard !Task.isCancelled, let model else { return }
                let next = snapshot(model)
                guard next != self.lastSnapshot else { return }
                self.lastSnapshot = next
                onChange(model)
            }
        }
    }

    deinit { pendingRefresh?.cancel() }
}
