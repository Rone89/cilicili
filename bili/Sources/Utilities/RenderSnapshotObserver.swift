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

/// Coalesces rapid main-actor publisher notifications into one deferred snapshot update per
/// turn, and holds updates while `defersUpdates` is true until flushed on resume.
@MainActor final class DeferredSnapshotCoalescer<Snapshot: Equatable> {
    private let makeSnapshot: @MainActor () -> Snapshot
    private let onPublish: @MainActor (Snapshot) -> Void
    private let onDeferred: @MainActor () -> Void
    private let onFlush: @MainActor () -> Void
    private var lastSnapshot: Snapshot
    private var cancellables = Set<AnyCancellable>()
    private(set) var publishTask: Task<Void, Never>?
    private var defersUpdates = false
    private var hasDeferredSnapshotUpdate = false

    init(
        initialSnapshot: Snapshot,
        changePublisher: AnyPublisher<Void, Never>,
        makeSnapshot: @escaping @MainActor () -> Snapshot,
        onPublish: @escaping @MainActor (Snapshot) -> Void,
        onDeferred: @escaping @MainActor () -> Void = {},
        onFlush: @escaping @MainActor () -> Void = {}
    ) {
        self.lastSnapshot = initialSnapshot
        self.makeSnapshot = makeSnapshot
        self.onPublish = onPublish
        self.onDeferred = onDeferred
        self.onFlush = onFlush
        changePublisher.sink { [weak self] in self?.schedulePublish() }.store(in: &cancellables)
    }

    deinit { publishTask?.cancel() }

    func setUpdatesDeferred(_ deferred: Bool) {
        guard defersUpdates != deferred else { return }
        defersUpdates = deferred
        if !deferred {
            publishTask?.cancel()
            publishTask = nil
            publishCurrentSnapshot()
        }
    }

    func schedulePublish() {
        if defersUpdates {
            markDeferredSnapshotUpdateIfNeeded()
            return
        }
        guard publishTask == nil else { return }
        publishTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, !Task.isCancelled else { return }
            self.publishTask = nil
            self.publishCurrentSnapshot()
        }
    }

    private func publishCurrentSnapshot() {
        let nextSnapshot = makeSnapshot()
        guard nextSnapshot != lastSnapshot else {
            hasDeferredSnapshotUpdate = false
            return
        }
        if defersUpdates {
            markDeferredSnapshotUpdateIfNeeded()
            return
        }
        let hadDeferred = hasDeferredSnapshotUpdate
        hasDeferredSnapshotUpdate = false
        lastSnapshot = nextSnapshot
        onPublish(nextSnapshot)
        if hadDeferred { onFlush() }
    }

    private func markDeferredSnapshotUpdateIfNeeded() {
        guard !hasDeferredSnapshotUpdate else { return }
        hasDeferredSnapshotUpdate = true
        onDeferred()
    }
}
