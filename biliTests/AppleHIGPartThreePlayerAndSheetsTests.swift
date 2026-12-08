import MediaAccessibility
import SwiftUI
import UIKit
import XCTest

@testable import bili

final class AppleHIGPartThreePlayerAndSheetsTests: XCTestCase {
    @MainActor func testCompactAndStandardPlayerControlSpacingPreventsExpandedHitTargetOverlap() {
        let sizes: [(CGSize, Bool)] = [
            (CGSize(width: 381, height: 214), false),
            (CGSize(width: 393, height: 221), false),
            (CGSize(width: 414, height: 233), false),
            (CGSize(width: 440, height: 248), false),
            (CGSize(width: 956, height: 440), true),
        ]
        for (size, isLandscape) in sizes {
            let metrics = PlayerNativeControlMetrics.adaptive(
                for: size, horizontalSizeClass: .compact,
                verticalSizeClass: isLandscape ? .compact : .regular,
                isFullscreen: isLandscape, isLandscapeFullscreen: isLandscape)
            let expandedSideInset = max((44 - metrics.controlHeight) / 2, 0)
            XCTAssertGreaterThanOrEqual(
                metrics.controlSpacing, expandedSideInset * 2,
                "Adjacent expanded hit targets overlap at width \(size.width): spacing=\(metrics.controlSpacing), inset=\(expandedSideInset)")
        }
    }

    func testHardwareKeyboardPolicyYieldsToTextInputAndClampsSeekTargets() {
        XCTAssertTrue(PlayerHardwareKeyboardPolicy.shouldHandleCommand(isTextInputActive: false, hasBlockingModal: false))
        XCTAssertFalse(PlayerHardwareKeyboardPolicy.shouldHandleCommand(isTextInputActive: true, hasBlockingModal: false))
        XCTAssertFalse(PlayerHardwareKeyboardPolicy.shouldHandleCommand(isTextInputActive: false, hasBlockingModal: true))
        XCTAssertEqual(
            PlayerHardwareKeyboardPolicy.resolvedSeekTarget(currentTime: 2, duration: 100, deltaSeconds: -5),
            0, accuracy: 0.001)
        XCTAssertEqual(
            PlayerHardwareKeyboardPolicy.resolvedSeekTarget(currentTime: 98, duration: 100, deltaSeconds: 5),
            100, accuracy: 0.001)
        XCTAssertEqual(
            PlayerHardwareKeyboardPolicy.resolvedSeekTarget(currentTime: 40, duration: 100, deltaSeconds: 5),
            45, accuracy: 0.001)
    }

    func testPlaybackDeveloperMenuGateHidesDebugControlsByDefault() {
        XCTAssertFalse(
            PlaybackDeveloperMenuPolicy.showsDebugControls(
                showsPlayerDebugEntries: false, showsRecoveryTestEntry: false))
        XCTAssertTrue(
            PlaybackDeveloperMenuPolicy.showsDebugControls(
                showsPlayerDebugEntries: true, showsRecoveryTestEntry: false))
        XCTAssertTrue(
            PlaybackDeveloperMenuPolicy.showsDebugControls(
                showsPlayerDebugEntries: false, showsRecoveryTestEntry: true))
    }

    func testCoinSheetStateAndNonBitcoinCoinSymbols() {
        XCTAssertEqual(VideoDetailCoinSheetState.resolve(currentCoinCount: 0), .available(remaining: 2))
        XCTAssertEqual(VideoDetailCoinSheetState.resolve(currentCoinCount: 1), .available(remaining: 1))
        XCTAssertEqual(VideoDetailCoinSheetState.resolve(currentCoinCount: 2), .alreadyFull)
        XCTAssertEqual(VideoDetailCoinSheetState.resolve(currentCoinCount: 3), .alreadyFull)
        XCTAssertNotNil(UIImage(systemName: BiliCoinSymbol.outline))
        XCTAssertNotNil(UIImage(systemName: BiliCoinSymbol.filled))
        XCTAssertFalse(BiliCoinSymbol.outline.contains("bitcoin"))
        XCTAssertFalse(BiliCoinSymbol.filled.contains("bitcoin"))
    }

    @MainActor func testSubtitleLayerRespectsSystemCaptionCharacterSize() {
        let small = VideoDetailPlayerSurfaceSubtitleLayer.resolvedFontSize(isFullscreen: false, relativeCharacterSize: 0.85)
        let medium = VideoDetailPlayerSurfaceSubtitleLayer.resolvedFontSize(isFullscreen: false, relativeCharacterSize: 1.0)
        let large = VideoDetailPlayerSurfaceSubtitleLayer.resolvedFontSize(isFullscreen: false, relativeCharacterSize: 1.25)
        let xl = VideoDetailPlayerSurfaceSubtitleLayer.resolvedFontSize(isFullscreen: false, relativeCharacterSize: 1.5)
        XCTAssertLessThan(small, medium)
        XCTAssertLessThan(medium, large)
        XCTAssertLessThan(large, xl)
        XCTAssertEqual(medium, 16)
        XCTAssertEqual(
            VideoDetailPlayerSurfaceSubtitleLayer.resolvedFontSize(isFullscreen: false, relativeCharacterSize: 0), 16)
        XCTAssertEqual(
            VideoDetailPlayerSurfaceSubtitleLayer.resolvedFontSize(isFullscreen: true, relativeCharacterSize: 1.0), 24)
    }
}
