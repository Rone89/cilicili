import UIKit
import XCTest

@testable import bili

@MainActor
final class AppleHIGPartOneAccessibilityTests: XCTestCase {
    private let lightTraits = UITraitCollection(traitsFrom: [
        UITraitCollection(userInterfaceStyle: .light),
        UITraitCollection(accessibilityContrast: .normal),
    ])
    private let lightHighContrastTraits = UITraitCollection(traitsFrom: [
        UITraitCollection(userInterfaceStyle: .light),
        UITraitCollection(accessibilityContrast: .high),
    ])
    private let darkTraits = UITraitCollection(traitsFrom: [
        UITraitCollection(userInterfaceStyle: .dark),
        UITraitCollection(accessibilityContrast: .normal),
    ])
    private let darkHighContrastTraits = UITraitCollection(traitsFrom: [
        UITraitCollection(userInterfaceStyle: .dark),
        UITraitCollection(accessibilityContrast: .high),
    ])

    private func composite(_ fg: UIColor, over bg: UIColor) -> UIColor {
        var fr: CGFloat = 0, fgG: CGFloat = 0, fb: CGFloat = 0, fa: CGFloat = 0
        var br: CGFloat = 0, bgG: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
        fg.getRed(&fr, green: &fgG, blue: &fb, alpha: &fa)
        bg.getRed(&br, green: &bgG, blue: &bb, alpha: &ba)
        return UIColor(
            red: fr * fa + br * (1 - fa),
            green: fgG * fa + bgG * (1 - fa),
            blue: fb * fa + bb * (1 - fa),
            alpha: 1
        )
    }

    func testAllThemeTintPresetsPassWCAGAAAcrossLightDarkHighContrastAndFilledSurfaces() {
        XCTAssertEqual(AppThemeTintColor.defaultHex, "#FB7299")
        XCTAssertEqual(AppThemeTintColor.tonePresets.count, 8)
        let lightGroupedBG = AppThemeTintColor.staticUIColor(hex: "#F2F2F7")
        let darkCardBG = AppThemeTintColor.staticUIColor(hex: "#1C1C1E")

        for preset in AppThemeTintColor.tonePresets {
            XCTAssertFalse(preset.name.isEmpty)
            XCTAssertEqual(AppThemeTintColor.displayName(for: preset.hex), preset.name)

            let fgDynamic = AppThemeTintColor.uiColor(for: preset.hex)
            let lightColor = fgDynamic.resolvedColor(with: lightTraits)
            let lightHCColor = fgDynamic.resolvedColor(with: lightHighContrastTraits)
            let darkColor = fgDynamic.resolvedColor(with: darkTraits)
            let darkHCColor = fgDynamic.resolvedColor(with: darkHighContrastTraits)

            let ratioLightWhite = AppThemeTintColor.wcagContrastRatio(between: lightColor, and: .white)
            let ratioLightGrouped = AppThemeTintColor.wcagContrastRatio(between: lightColor, and: lightGroupedBG)
            let ratioLightHCWhite = AppThemeTintColor.wcagContrastRatio(between: lightHCColor, and: .white)
            let ratioLightHCGrouped = AppThemeTintColor.wcagContrastRatio(between: lightHCColor, and: lightGroupedBG)
            let ratioDarkBlack = AppThemeTintColor.wcagContrastRatio(between: darkColor, and: .black)
            let ratioDarkCard = AppThemeTintColor.wcagContrastRatio(between: darkColor, and: darkCardBG)
            let ratioDarkHC = AppThemeTintColor.wcagContrastRatio(between: darkHCColor, and: .black)

            XCTAssertGreaterThanOrEqual(ratioLightWhite, 3.5, "\(preset.name) light on white below Apple UI floor")
            XCTAssertGreaterThanOrEqual(ratioLightGrouped, 3.2, "\(preset.name) light on grouped below UI floor")
            XCTAssertGreaterThanOrEqual(ratioLightHCWhite, 4.5, "\(preset.name) light HC on white failed WCAG AA")
            XCTAssertGreaterThanOrEqual(ratioLightHCGrouped, 4.5, "\(preset.name) light HC on grouped failed WCAG AA")
            XCTAssertGreaterThan(ratioLightHCWhite, ratioLightWhite, "\(preset.name) light HC should increase contrast")
            XCTAssertGreaterThanOrEqual(ratioDarkBlack, 4.5, "\(preset.name) dark on black failed WCAG AA")
            XCTAssertGreaterThanOrEqual(ratioDarkCard, 4.5, "\(preset.name) dark on card failed WCAG AA")
            XCTAssertGreaterThan(ratioDarkHC, ratioDarkBlack, "\(preset.name) dark HC should increase contrast")

            let filledLightColor = AppThemeTintColor.filledSurfaceUIColor(for: preset.hex).resolvedColor(with: lightTraits)
            let filledDarkColor = AppThemeTintColor.filledSurfaceUIColor(for: preset.hex).resolvedColor(with: darkTraits)
            let filledHCColor = AppThemeTintColor.filledSurfaceUIColor(for: preset.hex).resolvedColor(
                with: lightHighContrastTraits)
            if preset.hex == AppThemeTintColor.defaultHex {
                XCTAssertGreaterThanOrEqual(
                    ratioLightWhite, 4.5, "\(preset.name) light text on white should meet WCAG AA 4.5:1")
                XCTAssertGreaterThanOrEqual(
                    ratioLightGrouped, 4.5, "\(preset.name) light text on grouped background should meet WCAG AA 4.5:1")
                XCTAssertGreaterThanOrEqual(
                    AppThemeTintColor.wcagContrastRatio(between: .white, and: filledLightColor), 4.5,
                    "\(preset.name) white text on light filled CTA should meet WCAG AA 4.5:1")
                XCTAssertGreaterThanOrEqual(
                    AppThemeTintColor.wcagContrastRatio(between: .white, and: filledDarkColor), 4.5,
                    "\(preset.name) white text on dark filled CTA should meet WCAG AA 4.5:1")
            } else {
                XCTAssertEqual(filledLightColor, lightColor, "\(preset.name) normal light tint and fill should stay unified")
                XCTAssertEqual(filledDarkColor, darkColor, "\(preset.name) normal dark tint and fill should stay unified")
                XCTAssertGreaterThanOrEqual(
                    AppThemeTintColor.wcagContrastRatio(between: .white, and: filledLightColor), 3.5,
                    "\(preset.name) white text on normal light filled below UI floor")
                XCTAssertGreaterThanOrEqual(
                    AppThemeTintColor.wcagContrastRatio(between: .white, and: filledDarkColor), 3.1,
                    "\(preset.name) white text on normal dark filled below large-text AA floor")
            }
            XCTAssertGreaterThanOrEqual(
                AppThemeTintColor.wcagContrastRatio(between: .white, and: filledHCColor), 4.5,
                "\(preset.name) white text on high-contrast filled failed WCAG AA")

            let softChipBG = composite(lightColor.withAlphaComponent(0.12), over: lightGroupedBG)
            let softChipText = AppThemeTintColor.softBadgeTextUIColor(for: preset.hex).resolvedColor(with: lightTraits)
            let softChipRatio = AppThemeTintColor.wcagContrastRatio(between: softChipText, and: softChipBG)
            XCTAssertGreaterThanOrEqual(softChipRatio, 4.5, "\(preset.name) soft chip text failed WCAG AA")
        }
    }

    func testCustomBrightThemeTintColorAutoCalibratesForWCAGContrast() {
        let yellowHex = "#FFEE00"
        let lightGroupedBG = AppThemeTintColor.staticUIColor(hex: "#F2F2F7")
        let lightResolved = AppThemeTintColor.uiColor(for: yellowHex).resolvedColor(with: lightTraits)
        let lightHCResolved = AppThemeTintColor.uiColor(for: yellowHex).resolvedColor(with: lightHighContrastTraits)
        let filledResolved = AppThemeTintColor.filledSurfaceUIColor(for: yellowHex).resolvedColor(with: lightTraits)
        let filledHCResolved = AppThemeTintColor.filledSurfaceUIColor(for: yellowHex).resolvedColor(
            with: lightHighContrastTraits)

        XCTAssertGreaterThanOrEqual(
            AppThemeTintColor.wcagContrastRatio(between: lightResolved, and: lightGroupedBG), 3.2)
        XCTAssertGreaterThanOrEqual(
            AppThemeTintColor.wcagContrastRatio(between: lightHCResolved, and: lightGroupedBG), 4.5)
        XCTAssertGreaterThanOrEqual(
            AppThemeTintColor.wcagContrastRatio(between: .white, and: filledResolved), 3.4)
        XCTAssertGreaterThanOrEqual(
            AppThemeTintColor.wcagContrastRatio(between: .white, and: filledHCResolved), 4.5)
    }

    func testLiveSenderTealPassesWCAGAAInLightAndDarkModes() {
        let lightGroupedBG = AppThemeTintColor.staticUIColor(hex: "#F2F2F7")
        let darkCardBG = AppThemeTintColor.staticUIColor(hex: "#1C1C1E")
        let lightTeal = AppThemeTintColor.liveSenderTealUI.resolvedColor(with: lightTraits)
        let darkTeal = AppThemeTintColor.liveSenderTealUI.resolvedColor(with: darkTraits)
        let lightHCTeal = AppThemeTintColor.liveSenderTealUI.resolvedColor(with: lightHighContrastTraits)

        XCTAssertGreaterThanOrEqual(AppThemeTintColor.wcagContrastRatio(between: lightTeal, and: lightGroupedBG), 4.5)
        XCTAssertGreaterThanOrEqual(AppThemeTintColor.wcagContrastRatio(between: darkTeal, and: darkCardBG), 4.5)
        XCTAssertGreaterThan(
            AppThemeTintColor.wcagContrastRatio(between: lightHCTeal, and: lightGroupedBG),
            AppThemeTintColor.wcagContrastRatio(between: lightTeal, and: lightGroupedBG))
    }

    func testCommentPaletteSecondaryMetaPassesWCAGAAAndHighContrast() {
        let lightGroupedBG = AppThemeTintColor.staticUIColor(hex: "#F2F2F7")
        let metaLight = composite(CommentPalette.secondaryMetaUI.resolvedColor(with: lightTraits), over: lightGroupedBG)
        let metaLightHC = composite(
            CommentPalette.secondaryMetaUI.resolvedColor(with: lightHighContrastTraits), over: lightGroupedBG)
        let ratio = AppThemeTintColor.wcagContrastRatio(between: metaLight, and: lightGroupedBG)
        let ratioHC = AppThemeTintColor.wcagContrastRatio(between: metaLightHC, and: lightGroupedBG)
        XCTAssertGreaterThanOrEqual(ratio, 4.5)
        XCTAssertGreaterThan(ratioHC, ratio)
    }

    func testVideoCardDisplayModelAccessibilitySummaryIncludesMetadata() {
        let video = VideoItem(
            bvid: "BV1TEST", aid: 1001, title: "测试视频标题", pic: nil, desc: nil, duration: 125, pubdate: nil,
            owner: VideoOwner(mid: 42, name: "极客工坊", face: nil),
            stat: VideoStat(view: 12_300, danmaku: nil, reply: nil, like: nil, coin: nil, favorite: nil),
            cid: nil, pages: nil, dimension: nil
        )
        let display = VideoCardDisplayModel(video: video)
        XCTAssertTrue(display.accessibilitySummary.contains("测试视频标题"))
        XCTAssertTrue(display.accessibilitySummary.contains("极客工坊"))
        XCTAssertTrue(display.accessibilitySummary.contains("02:05"))
        XCTAssertTrue(display.accessibilitySummary.contains("播放量"))
    }

    func testVideoCoverBottomScrimAndPinnedProgressBarAccessibilityFloors() {
        let scrim = VideoCoverBottomScrim()
        let blendedOnWhite = composite(UIColor.black.withAlphaComponent(scrim.opacity), over: .white)
        XCTAssertGreaterThanOrEqual(AppThemeTintColor.wcagContrastRatio(between: .white, and: blendedOnWhite), 4.5)
        XCTAssertGreaterThanOrEqual(VideoDetailPinnedProgressBar.height, 28)
    }
}
