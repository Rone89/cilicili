import XCTest

@testable import bili

final class HomeFeedImagePrefetchPolicyTests: XCTestCase {
    @MainActor func testInitialPrefetchAdaptsToLayoutAndEnvironment() {
        XCTAssertEqual(
            HomeFeedImagePrefetchPolicy.initialPrefetchLimit(layout: .singleColumn, isConservative: false), 8)
        XCTAssertEqual(
            HomeFeedImagePrefetchPolicy.initialPrefetchLimit(layout: .doubleColumn, isConservative: false), 12)
        XCTAssertEqual(
            HomeFeedImagePrefetchPolicy.initialPrefetchLimit(layout: .doubleColumn, isConservative: true), 4)
        XCTAssertEqual(HomeFeedImagePrefetchPolicy.maximumConcurrentLoads(isConservative: false), 6)
        XCTAssertEqual(HomeFeedImagePrefetchPolicy.maximumConcurrentLoads(isConservative: true), 2)
        XCTAssertEqual(HomeFeedImagePrefetchPolicy.lookaheadDebounceNanoseconds(), 30_000_000)
    }
    @MainActor func testLookaheadStartsBeyondVisibleViewport() {
        XCTAssertEqual(HomeFeedImagePrefetchPolicy.lookaheadStartIndex(visibleIndex: 3, layout: .singleColumn), 6)
        XCTAssertEqual(HomeFeedImagePrefetchPolicy.lookaheadStartIndex(visibleIndex: 3, layout: .doubleColumn), 7)
    }
    @MainActor func testBorderedSingleColumnProfileMatchesRenderedCoverDimensions() throws {
        let profile = HomeFeedCoverPrefetchProfile.make(
            layout: .borderedSingleColumn,
            metrics: HomeFeedLayoutMetrics(mode: .borderedSingleColumn, containerWidth: 390), displayScale: 3)
        let source = try XCTUnwrap(profile.source(for: "https://i0.hdslb.com/bfs/archive/example.jpg"))
        XCTAssertEqual(profile.targetPixelSize, 432)
        XCTAssertTrue(source.url.absoluteString.contains("@432w_272h"))
    }
}
