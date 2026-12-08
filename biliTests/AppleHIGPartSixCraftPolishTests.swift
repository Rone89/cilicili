import SwiftUI
import UIKit
import XCTest

@testable import bili

final class AppleHIGPartSixCraftPolishTests: XCTestCase {
    func testZoomyViewerInteractionPolicyHandlesKeyboardSteppingAndAssistiveToastDuration() {
        let ids = ["img-1", "img-2", "img-3"]
        XCTAssertNil(ZoomyViewerInteractionPolicy.adjacentItemID(itemIDs: ids, currentID: "img-1", delta: -1))
        XCTAssertEqual(ZoomyViewerInteractionPolicy.adjacentItemID(itemIDs: ids, currentID: "img-1", delta: 1), "img-2")
        XCTAssertEqual(ZoomyViewerInteractionPolicy.adjacentItemID(itemIDs: ids, currentID: "img-2", delta: -1), "img-1")
        XCTAssertEqual(ZoomyViewerInteractionPolicy.adjacentItemID(itemIDs: ids, currentID: "img-2", delta: 1), "img-3")
        XCTAssertNil(ZoomyViewerInteractionPolicy.adjacentItemID(itemIDs: ids, currentID: "img-3", delta: 1))
        XCTAssertEqual(
            ZoomyViewerInteractionPolicy.pageCounterAccessibilityLabel(currentIndex: 1, totalCount: 9),
            "第 2 张，共 9 张")
        XCTAssertGreaterThan(
            ZoomyViewerInteractionPolicy.toastAutoDismissNanoseconds(isAssistiveTechActive: true),
            ZoomyViewerInteractionPolicy.toastAutoDismissNanoseconds(isAssistiveTechActive: false))

        let notchInsets = ZoomyViewerInteractionPolicy.chromeEdgeInsets(
            for: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0))
        XCTAssertEqual(notchInsets.top, 70)
        XCTAssertEqual(notchInsets.bottom, 46)
        XCTAssertEqual(notchInsets.leading, 16)
        XCTAssertEqual(notchInsets.trailing, 16)

        let zeroInsets = ZoomyViewerInteractionPolicy.chromeEdgeInsets(for: .zero)
        XCTAssertEqual(zeroInsets.top, 24)
        XCTAssertEqual(zeroInsets.bottom, 24)
    }

    func testResourceCacheCategoryBreakdownComputesSafeFractionsAndTotals() {
        let empty = ResourceCacheCategoryBreakdown(imageBytes: 0, videoBytes: 0, otherBytes: 0)
        XCTAssertEqual(empty.totalBytes, 0)
        XCTAssertEqual(empty.imageFraction, 0)
        XCTAssertEqual(empty.videoFraction, 0)
        XCTAssertEqual(empty.otherFraction, 0)

        let breakdown = ResourceCacheCategoryBreakdown(imageBytes: 50, videoBytes: 30, otherBytes: 20)
        XCTAssertEqual(breakdown.totalBytes, 100)
        XCTAssertEqual(breakdown.imageFraction, 0.5, accuracy: 0.0001)
        XCTAssertEqual(breakdown.videoFraction, 0.3, accuracy: 0.0001)
        XCTAssertEqual(breakdown.otherFraction, 0.2, accuracy: 0.0001)
    }

    func testVideoDetailRelatedEmptyStatePolicyDistinguishesEmptyFromFailure() {
        let loadedEmptyState = VideoDetailRelatedEmptyStatePolicy.resolvedLoadedState(filteredCount: 0)
        XCTAssertEqual(loadedEmptyState, .loaded)
        XCTAssertEqual(
            VideoDetailRelatedEmptyStatePolicy.presentationKind(itemCount: 0, state: loadedEmptyState),
            .empty)
        XCTAssertEqual(
            VideoDetailRelatedEmptyStatePolicy.presentationKind(itemCount: 0, state: .failed("网络超时")),
            .failed("网络超时"))
        XCTAssertEqual(
            VideoDetailRelatedEmptyStatePolicy.presentationKind(itemCount: 3, state: .loaded),
            .items)
        XCTAssertEqual(
            VideoDetailRelatedEmptyStatePolicy.presentationKind(itemCount: 0, state: .loading),
            .loading)
    }
}
