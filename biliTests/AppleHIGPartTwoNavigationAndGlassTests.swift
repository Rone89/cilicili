import SwiftUI
import UIKit
import XCTest

@testable import bili

final class AppleHIGPartTwoNavigationAndGlassTests: XCTestCase {
    func testHomeFeedEmptyAndFailedStatesAreMutuallyExclusive() {
        XCTAssertEqual(HomeFeedEmptyStatePresentation.resolve(videoCount: 0, state: .idle), .content)
        XCTAssertEqual(HomeFeedEmptyStatePresentation.resolve(videoCount: 0, state: .loading), .content)
        XCTAssertEqual(HomeFeedEmptyStatePresentation.resolve(videoCount: 0, state: .loaded), .empty)
        XCTAssertEqual(
            HomeFeedEmptyStatePresentation.resolve(videoCount: 0, state: .failed("网络不可用")),
            .failed("网络不可用"))
        XCTAssertEqual(
            HomeFeedEmptyStatePresentation.resolve(videoCount: 4, state: .failed("刷新失败")),
            .content)
        XCTAssertEqual(
            HomeFeedEmptyStatePresentation.resolve(videoCount: 4, state: .loaded),
            .content)
    }

    func testAdaptiveGlassPolicyFallsBackForReduceTransparencyAndIncreaseContrast() {
        XCTAssertEqual(
            BiliAdaptiveGlassPolicy.resolve(reduceTransparency: false, colorSchemeContrast: .standard),
            .liquidGlass)
        XCTAssertEqual(
            BiliAdaptiveGlassPolicy.resolve(reduceTransparency: true, colorSchemeContrast: .standard),
            .opaqueHighContrast)
        XCTAssertEqual(
            BiliAdaptiveGlassPolicy.resolve(reduceTransparency: false, colorSchemeContrast: .increased),
            .opaqueHighContrast)
        XCTAssertEqual(
            BiliAdaptiveGlassPolicy.resolve(reduceTransparency: true, colorSchemeContrast: .increased),
            .opaqueHighContrast)
    }

    func testAppTabSymbolsAreValidAndUseFilledVariantsForPrimaryTabs() {
        for tab in AppTab.allCases {
            XCTAssertNotNil(
                UIImage(systemName: tab.systemImage),
                "AppTab.\(tab.rawValue) symbol '\(tab.systemImage)' must exist in SF Symbols")
        }
        let filledTabs: [AppTab] = [.home, .favorites, .messages, .watchLater, .live, .mine]
        for tab in filledTabs {
            XCTAssertTrue(
                tab.systemImage.hasSuffix(".fill"),
                "AppTab.\(tab.rawValue) should use filled SF Symbol per Apple HIG tab-bars.md, got '\(tab.systemImage)'")
        }
    }
}
