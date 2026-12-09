import XCTest

@testable import bili

final class AppleHIGPartTwentyOneCraftTests: XCTestCase {
    func testTopScrollEdgePolicyRestoresRootAutomaticAndSheetSoftBlur() {
        XCTAssertFalse(
            TopScrollEdgePolicy.usesSoftTopScrollEdge(inSheetContainer: false),
            "Root and pushed full-screen pages should keep `.automatic` top scroll edge"
        )
        XCTAssertTrue(
            TopScrollEdgePolicy.hidesNavigationBarBackground(inSheetContainer: false),
            "Root and pushed full-screen pages should keep `.toolbarBackground(.hidden, for: .navigationBar)`"
        )
        XCTAssertTrue(
            TopScrollEdgePolicy.usesSoftTopScrollEdge(inSheetContainer: true),
            "Modal sheet containers should retain `.soft` top scroll edge blur"
        )
        XCTAssertFalse(
            TopScrollEdgePolicy.hidesNavigationBarBackground(inSheetContainer: true),
            "Modal sheet containers should keep `.automatic` navigation bar background"
        )
    }

    func testVideoDetailActionCountFormatterUsesExactBelowThousandAndCompactKMUnitsAbove() {
        XCTAssertNil(VideoDetailActionCountFormatter.badgeText(for: nil))
        XCTAssertNil(VideoDetailActionCountFormatter.badgeText(for: 0))
        XCTAssertNil(VideoDetailActionCountFormatter.badgeText(for: -10))

        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 1), "1")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 37), "37")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 999), "999")

        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 1_000), "1k")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 1_099), "1k")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 2_200), "2.2k")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 9_999), "9.9k")

        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 10_000), "10k")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 100_000), "100k")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 999_999), "999k")

        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 1_000_000), "1m")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 1_250_000), "1.2m")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 10_000_000), "10m")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 1_000_000_000), "1b")
    }

    func testVideoDetailActionCountBadgePolicyClampsHorizontalOffsetSafelyAcrossWidths() {
        XCTAssertTrue(VideoDetailActionCountBadgePolicy.usesCornerBadgeOnCircularButtons)
        XCTAssertFalse(VideoDetailActionCountBadgePolicy.usesBorderStroke)
        XCTAssertGreaterThanOrEqual(VideoDetailActionCountBadgePolicy.minimumHeight, 16)
        XCTAssertGreaterThan(VideoDetailActionCountBadgePolicy.primaryShadowRadius, 0)
        XCTAssertGreaterThan(VideoDetailActionCountBadgePolicy.ambientShadowRadius, VideoDetailActionCountBadgePolicy.primaryShadowRadius)
        XCTAssertLessThan(VideoDetailActionCountBadgePolicy.verticalOffset, 0)

        let compactLayout = VideoDetailActionStripLayout(contentWidth: 358)
        let narrowLayout = VideoDetailActionStripLayout(contentWidth: 240)
        let shortOffsetCompact = VideoDetailActionCountBadgePolicy.horizontalOffset(
            for: "37", availableInterItemSpacing: compactLayout.actionSpacing)
        let longOffsetCompact = VideoDetailActionCountBadgePolicy.horizontalOffset(
            for: "100k", availableInterItemSpacing: compactLayout.actionSpacing)
        XCTAssertEqual(shortOffsetCompact, 6.5, accuracy: 0.001)
        XCTAssertEqual(longOffsetCompact, 9.0, accuracy: 0.001)

        let narrowOffset = VideoDetailActionCountBadgePolicy.horizontalOffset(
            for: "100k", availableInterItemSpacing: narrowLayout.actionSpacing)
        XCTAssertLessThanOrEqual(narrowOffset, max(2, narrowLayout.actionSpacing * 0.42) + 0.001)
        XCTAssertGreaterThanOrEqual(narrowOffset, 2)
    }
}
