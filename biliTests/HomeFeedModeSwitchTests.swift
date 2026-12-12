import XCTest

@testable import bili

final class HomeFeedModeSwitchTests: XCTestCase {
    @MainActor func testDelayedPortraitOpenOnlyConsumesTheLatestHomeTap() throws {
        let gate = HomePortraitFeedOpenGate()
        let first = try XCTUnwrap(gate.begin("A"))
        XCTAssertNil(gate.begin("A"))
        let second = try XCTUnwrap(gate.begin("B"))
        XCTAssertFalse(gate.consume(first))
        XCTAssertTrue(gate.consume(second))
        XCTAssertFalse(gate.consume(second))
        let cancelled = try XCTUnwrap(gate.begin("A"))
        gate.cancel()
        let replacement = try XCTUnwrap(gate.begin("A"))
        XCTAssertFalse(gate.consume(cancelled))
        XCTAssertTrue(gate.consume(replacement))
    }

    @MainActor func testPopularToRecommendSkipsRefreshWhenContentWasRestored() {
        XCTAssertFalse(HomeFeedMode.recommend.requiresRefreshAfterSwitch(from: .popular, restoredContent: true))
    }
    @MainActor func testPopularToRecommendRefreshesWithoutRestoredContent() {
        XCTAssertTrue(HomeFeedMode.recommend.requiresRefreshAfterSwitch(from: .popular, restoredContent: false))
    }
    @MainActor func testRecommendToPopularStillRefreshes() {
        XCTAssertTrue(HomeFeedMode.popular.requiresRefreshAfterSwitch(from: .recommend, restoredContent: true))
    }
}
