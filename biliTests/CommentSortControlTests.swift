import SwiftUI
import UIKit
import XCTest
@testable import bili

final class CommentSortControlTests: XCTestCase {
    @MainActor
    func testCommentSortToggleAndPresentationMetadata() {
        XCTAssertEqual(CommentSort.hot.toggled, .time)
        XCTAssertEqual(CommentSort.time.toggled, .hot)

        XCTAssertEqual(CommentSort.hot.title, "最热")
        XCTAssertEqual(CommentSort.time.title, "最新")
        XCTAssertEqual(CommentSort.hot.shortSortLabel, "热度")
        XCTAssertEqual(CommentSort.time.shortSortLabel, "时间")
        XCTAssertEqual(CommentSort.hot.menuItemTitle, "按热度排序")
        XCTAssertEqual(CommentSort.time.menuItemTitle, "按时间排序")
        XCTAssertEqual(CommentSort.hot.symbolName, "flame")
        XCTAssertEqual(CommentSort.time.symbolName, "clock")
        XCTAssertEqual(
            CommentSort.hot.shortSortLabel.count,
            CommentSort.time.shortSortLabel.count,
            "Short sort labels should have equal CJK character count to avoid horizontal jitter when toggling"
        )
        XCTAssertEqual(CommentComposerTriggerButton.placeholder, "加入评论大军……")
        XCTAssertGreaterThanOrEqual(CommentComposerTriggerButton.minHeight, 40)
    }

    @MainActor
    func testCommentComposerAndSortControlMatchHeightAcrossDynamicTypeSizes() {
        let sizes: [DynamicTypeSize] = [.xSmall, .small, .large, .xxLarge, .accessibility1]
        for dynamicTypeSize in sizes {
            let composerHost = UIHostingController(
                rootView: CommentComposerTriggerButton(action: {})
                    .dynamicTypeSize(dynamicTypeSize)
            )
            let sortHost = UIHostingController(
                rootView: CommentSortControl(selectedSort: .hot, selectSort: { _ in })
                    .dynamicTypeSize(dynamicTypeSize)
            )

            let composerSize = composerHost.sizeThatFits(
                in: CGSize(width: 311, height: UIView.layoutFittingExpandedSize.height)
            )
            let sortSize = sortHost.sizeThatFits(
                in: CGSize(width: 440, height: UIView.layoutFittingExpandedSize.height)
            )

            XCTAssertGreaterThanOrEqual(
                composerSize.height,
                CommentHeaderMetrics.controlMinHeight,
                "composer height below minHeight at \(dynamicTypeSize): \(composerSize.height)"
            )
            XCTAssertEqual(
                composerSize.height,
                sortSize.height,
                accuracy: 0.5,
                "composer (\(composerSize.height)) and sort (\(sortSize.height)) height diverged at \(dynamicTypeSize)"
            )
        }
    }
}
