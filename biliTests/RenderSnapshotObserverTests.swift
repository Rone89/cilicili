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

    func testReleasingObserverCancelsScheduledRefreshWithoutRetainingModel() async {
        var model: Model? = Model()
        weak var weakModel = model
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
