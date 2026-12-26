import Combine
import XCTest

@testable import bili

@MainActor final class RenderSnapshotObserverTests: XCTestCase {
    @MainActor private final class Model: ObservableObject {
        @Published var value = 0
        @Published var unrelated = 0
    }

    func testSynchronousUpdatesCompareOnceAndIgnoreUnrelatedChanges() async {
        let model = Model()
        var reads = 0
        var changes = [Int]()
        let observer = RenderSnapshotObserver(model, snapshot: { model in
            reads += 1
            return model.value
        }, onChange: { changes.append($0.value) })
        model.value = 1
        model.value = 2
        model.unrelated = 3
        await observer.pendingRefresh?.value
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(changes, [2])
        model.unrelated = 4
        await observer.pendingRefresh?.value
        XCTAssertEqual(reads, 3)
        XCTAssertEqual(changes, [2])
    }

    func testReplacingDelayedObservationOnlyPublishesTheNewFeed() async {
        let old = Model(), new = Model()
        var changes = [Int]()
        func observe(_ model: Model) -> RenderSnapshotObserver<Int> {
            RenderSnapshotObserver(model, delay: .milliseconds(16), snapshot: { $0.value },
                onChange: { changes.append($0.value) })
        }
        var observer = observe(old)
        old.value = 1
        let cancelled = observer.pendingRefresh
        observer = observe(new)
        old.value = 2
        new.value = 3
        new.value = 4
        await cancelled?.value
        await observer.pendingRefresh?.value
        XCTAssertEqual(cancelled?.isCancelled, true)
        XCTAssertEqual(changes, [4])
    }

    func testReleasingObserverCancelsScheduledRefreshWithoutRetainingModel() async {
        var model: Model? = Model()
        weak let weakModel = model
        var observer: RenderSnapshotObserver<Int>? = RenderSnapshotObserver(
            model!, delay: .milliseconds(16), snapshot: { $0.value }, onChange: { _ in XCTFail("Stale update") })
        model?.value = 1
        let pending = observer?.pendingRefresh
        model = nil
        XCTAssertNil(weakModel)
        observer = nil
        XCTAssertEqual(pending?.isCancelled, true)
        await pending?.value
    }
}
