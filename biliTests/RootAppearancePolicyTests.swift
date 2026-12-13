import SwiftUI
import UIKit
import XCTest

@testable import bili

@MainActor
final class RootAppearancePolicyTests: XCTestCase {
    func testFollowingLightDeviceKeepsPagesLightWhileVideoPageForcesWindowDark() {
        let content = RootAppearancePolicy.contentColorScheme(appearanceMode: .system, systemColorScheme: .light)
        XCTAssertEqual(content, .light)
        let usesContrast = RootAppearancePolicy.usesVideoStatusBarContrast(
            isRequested: true, contentColorScheme: content, isDuoInnerDisplay: false, isDuoFoldedCoverDisplay: false)
        XCTAssertTrue(usesContrast)
        XCTAssertEqual(
            RootAppearancePolicy.windowColorScheme(usesVideoStatusBarContrast: usesContrast, appearanceMode: .system),
            .dark)
        XCTAssertNil(RootAppearancePolicy.windowColorScheme(usesVideoStatusBarContrast: false, appearanceMode: .system))
    }

    func testDarkAppearanceNeverForcesTheWindow() {
        let cases: [(AppAppearanceMode, ColorScheme)] = [(.system, .dark), (.dark, .light), (.dark, .dark)]
        for (mode, device) in cases {
            let content = RootAppearancePolicy.contentColorScheme(appearanceMode: mode, systemColorScheme: device)
            XCTAssertEqual(content, .dark)
            XCTAssertFalse(
                RootAppearancePolicy.usesVideoStatusBarContrast(
                    isRequested: true, contentColorScheme: content, isDuoInnerDisplay: false,
                    isDuoFoldedCoverDisplay: false))
            XCTAssertEqual(
                RootAppearancePolicy.windowColorScheme(usesVideoStatusBarContrast: false, appearanceMode: mode),
                mode.preferredColorScheme)
        }
    }

    func testManualLightAppearanceStaysLightOnDarkDevice() {
        let content = RootAppearancePolicy.contentColorScheme(appearanceMode: .light, systemColorScheme: .dark)
        XCTAssertEqual(content, .light)
        XCTAssertTrue(
            RootAppearancePolicy.usesVideoStatusBarContrast(
                isRequested: true, contentColorScheme: content, isDuoInnerDisplay: false,
                isDuoFoldedCoverDisplay: false))
        XCTAssertEqual(
            RootAppearancePolicy.windowColorScheme(usesVideoStatusBarContrast: false, appearanceMode: .light), .light)
    }

    func testStatusBarContrastNeedsARequestAndAPlainDisplay() {
        XCTAssertFalse(
            RootAppearancePolicy.usesVideoStatusBarContrast(
                isRequested: false, contentColorScheme: .light, isDuoInnerDisplay: false,
                isDuoFoldedCoverDisplay: false))
        XCTAssertFalse(
            RootAppearancePolicy.usesVideoStatusBarContrast(
                isRequested: true, contentColorScheme: .light, isDuoInnerDisplay: true,
                isDuoFoldedCoverDisplay: false))
        XCTAssertFalse(
            RootAppearancePolicy.usesVideoStatusBarContrast(
                isRequested: true, contentColorScheme: .light, isDuoInnerDisplay: false,
                isDuoFoldedCoverDisplay: true))
    }

    func testUserInterfaceStyleMapping() {
        XCTAssertEqual(RootSystemAppearance.colorScheme(for: .light), .light)
        XCTAssertEqual(RootSystemAppearance.colorScheme(for: .dark), .dark)
        XCTAssertNil(RootSystemAppearance.colorScheme(for: .unspecified))
        XCTAssertNil(RootSystemAppearance.colorScheme(in: nil))
    }

    /// The device setting must not follow the dark override the root applies on video pages, whether that override sits
    /// on a window or on the window scene.
    func testDeviceAppearanceIgnoresWindowAndSceneOverrides() throws {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            throw XCTSkip("The test host has no window scene.")
        }
        let deviceScheme = try XCTUnwrap(
            RootSystemAppearance.colorScheme(for: scene.screen.traitCollection.userInterfaceStyle),
            "The screen must report the device's light/dark setting.")
        XCTAssertEqual(RootSystemAppearance.colorScheme(in: scene), deviceScheme)
        let opposite: UIUserInterfaceStyle = deviceScheme == .dark ? .light : .dark

        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = opposite
        XCTAssertEqual(RootSystemAppearance.colorScheme(in: scene), deviceScheme, "Window override leaked in.")

        // Reading `traitOverrides.userInterfaceStyle` raises when no override is set, so read it only when one exists.
        let previousSceneStyle: UIUserInterfaceStyle? =
            scene.traitOverrides.contains(UITraitUserInterfaceStyle.self)
            ? scene.traitOverrides.userInterfaceStyle : nil
        defer {
            if let previousSceneStyle {
                scene.traitOverrides.userInterfaceStyle = previousSceneStyle
            } else {
                scene.traitOverrides.remove(UITraitUserInterfaceStyle.self)
            }
            window.isHidden = true
        }
        scene.traitOverrides.userInterfaceStyle = opposite
        XCTAssertEqual(RootSystemAppearance.colorScheme(in: scene), deviceScheme, "Scene override leaked in.")
    }
}
