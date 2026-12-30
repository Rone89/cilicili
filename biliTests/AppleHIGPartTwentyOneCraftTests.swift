import SwiftUI
import UIKit
import XCTest

@testable import bili

final class AppleHIGPartTwentyOneCraftTests: XCTestCase {
    @MainActor func testTopScrollEdgePolicyUsesAutomaticRootAndSoftPushedAndSheetWithMatchingBarBackground() {
        XCTAssertFalse(
            TopScrollEdgePolicy.usesSoftTopScrollEdge(inSheetContainer: false, isPresented: false),
            "Root tabs should use `.automatic` top scroll edge"
        )
        XCTAssertTrue(
            TopScrollEdgePolicy.hidesNavigationBarBackground(inSheetContainer: false, isPresented: false),
            "Root tabs should keep `.toolbarBackground(.hidden, for: .navigationBar)`"
        )
        XCTAssertTrue(
            TopScrollEdgePolicy.usesSoftTopScrollEdge(inSheetContainer: false, isPresented: true),
            "Pushed secondary pages should use `.soft` top scroll edge blur"
        )
        XCTAssertFalse(
            TopScrollEdgePolicy.hidesNavigationBarBackground(inSheetContainer: false, isPresented: true),
            "Pushed secondary pages should keep `.automatic` navigation bar background for `.soft` edge"
        )
        XCTAssertTrue(
            TopScrollEdgePolicy.usesSoftTopScrollEdge(inSheetContainer: true, isPresented: false),
            "Embedded sheet containers should retain `.soft` top scroll edge blur"
        )
        XCTAssertFalse(
            TopScrollEdgePolicy.hidesNavigationBarBackground(inSheetContainer: true, isPresented: false),
            "Embedded sheet containers should keep `.automatic` navigation bar background (Scheme C)"
        )
        XCTAssertTrue(
            TopScrollEdgePolicy.usesSoftTopScrollEdge(inSheetContainer: true, isPresented: true),
            "Presented modal sheet containers should retain `.soft` top scroll edge blur"
        )
        XCTAssertFalse(
            TopScrollEdgePolicy.hidesNavigationBarBackground(inSheetContainer: true, isPresented: true),
            "Presented modal sheet containers should keep `.automatic` navigation bar background (Scheme C)"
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
        XCTAssertTrue(VideoDetailActionCountBadgePolicy.placesGlassBadgesOutsideGlassContainer)
        XCTAssertFalse(VideoDetailActionCountBadgePolicy.usesBorderStroke)
        XCTAssertGreaterThanOrEqual(VideoDetailActionCountBadgePolicy.minimumHeight, 16)
        XCTAssertGreaterThan(VideoDetailActionCountBadgePolicy.primaryShadowRadius, 0)
        XCTAssertGreaterThan(VideoDetailActionCountBadgePolicy.ambientShadowRadius, VideoDetailActionCountBadgePolicy.primaryShadowRadius)
        XCTAssertLessThan(VideoDetailActionCountBadgePolicy.verticalOffset, 0)

        let pink = Color(red: 0.98, green: 0.45, blue: 0.60)
        XCTAssertEqual(
            VideoDetailActionStripPalette.buttonTintColor(isSelected: false, usesPlain: false, appTintColor: pink),
            Color.primary,
            "液态玻璃按钮未选中态必须显式绑定中性 .primary，防止继承根视图粉色主题 tint")
        XCTAssertEqual(
            VideoDetailActionStripPalette.buttonTintColor(isSelected: false, usesPlain: true, appTintColor: pink),
            Color.secondary,
            "普通样式未选中态对齐 App Store .gray() 浅灰底 + 次级灰 .secondary 图标")
        XCTAssertEqual(
            VideoDetailActionStripPalette.plainBackgroundColor(isSelected: false, colorScheme: .light, appTintColor: pink),
            Color(uiColor: .tertiarySystemFill))
        XCTAssertEqual(
            VideoDetailActionStripPalette.buttonTintColor(isSelected: true, usesPlain: false, appTintColor: pink),
            pink)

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

        XCTAssertFalse(
            VideoDetailActionStripLayoutPolicy.usesWideOwnerCapsuleStrip(contentWidth: 968, userInterfaceIdiom: .phone))
        XCTAssertTrue(
            VideoDetailActionStripLayoutPolicy.usesWideOwnerCapsuleStrip(
                contentWidth: 596, userInterfaceIdiom: .phone, isDuoUnfoldedInnerDisplay: true))
        XCTAssertFalse(
            VideoDetailActionStripLayoutPolicy.usesWideOwnerCapsuleStrip(
                contentWidth: 480, userInterfaceIdiom: .phone, isDuoUnfoldedInnerDisplay: true))
        XCTAssertFalse(
            VideoDetailActionStripLayoutPolicy.usesWideOwnerCapsuleStrip(contentWidth: 480, userInterfaceIdiom: .pad))
        XCTAssertTrue(
            VideoDetailActionStripLayoutPolicy.usesWideOwnerCapsuleStrip(contentWidth: 560, userInterfaceIdiom: .pad))
        XCTAssertTrue(
            VideoDetailActionStripLayoutPolicy.usesWideOwnerCapsuleStrip(contentWidth: 858, userInterfaceIdiom: .pad))
        XCTAssertEqual(VideoDetailActionStripLayoutPolicy.wideCircularActionSpacing(for: 679), 16)
        XCTAssertEqual(VideoDetailActionStripLayoutPolicy.wideCircularActionSpacing(for: 680), 22)
        XCTAssertEqual(VideoDetailActionStripLayoutPolicy.wideCircularActionSpacing(for: 900), 22)
        XCTAssertTrue(
            VideoDetailBottomToolbarModifier.showsSplitToolbarBackButton(
                isHidden: false, isTwoColumnSplit: true, isVerticalRightRail: false,
                isPausedCollapsedToolbarVisible: false))
        XCTAssertFalse(
            VideoDetailBottomToolbarModifier.showsSplitToolbarBackButton(
                isHidden: true, isTwoColumnSplit: true, isVerticalRightRail: false,
                isPausedCollapsedToolbarVisible: false))
        XCTAssertFalse(
            VideoDetailBottomToolbarModifier.showsSplitToolbarBackButton(
                isHidden: false, isTwoColumnSplit: true, isVerticalRightRail: true,
                isPausedCollapsedToolbarVisible: false))
        XCTAssertFalse(
            VideoDetailBottomToolbarModifier.showsSplitToolbarBackButton(
                isHidden: false, isTwoColumnSplit: false, isVerticalRightRail: false,
                isPausedCollapsedToolbarVisible: false))
        XCTAssertTrue(
            VideoDetailBottomToolbarModifier.showsSplitToolbarBackButton(
                isHidden: true, isTwoColumnSplit: true, isVerticalRightRail: false,
                isPausedCollapsedToolbarVisible: false, allowsWhenImmersiveSplit: true))
        XCTAssertFalse(
            VideoDetailBottomToolbarModifier.showsSplitToolbarBackButton(
                isHidden: false, isTwoColumnSplit: true, isVerticalRightRail: false,
                isPausedCollapsedToolbarVisible: true))
        XCTAssertFalse(
            VideoDetailActionStripLayoutPolicy.effectiveShowsActionCounts(
                settingEnabled: false, userInterfaceIdiom: .pad))
        XCTAssertTrue(
            VideoDetailActionStripLayoutPolicy.effectiveShowsActionCounts(
                settingEnabled: true, userInterfaceIdiom: .pad))
        XCTAssertFalse(
            VideoDetailActionStripLayoutPolicy.effectiveShowsActionCounts(
                settingEnabled: false, userInterfaceIdiom: .phone))
        XCTAssertTrue(
            VideoDetailActionStripLayoutPolicy.effectiveShowsActionCounts(
                settingEnabled: true, userInterfaceIdiom: .phone))
    }

    @MainActor
    func testLiquidGlassActionStripRendersNeutralIconsAndBadgesAboveGlassPlatter() async throws {
        let deps = AppDependencies()
        let pink = Color(red: 0.98, green: 0.45, blue: 0.60)
        let model = VideoDetailActionStripModel(
            owner: VideoOwner(mid: 1, name: "测试UP", face: nil),
            aid: 123, bvid: "BV1test", canFavorite: true,
            shareURL: nil, shareSubject: "test", shareMessage: "test",
            contentWidth: 358,
            isFollowing: true, isLiked: false, isCoined: false, isFavorited: false,
            coinCount: 0,
            isMutatingLike: false, isMutatingCoin: false, isMutatingFavorite: false, isMutatingFollow: false,
            likeCount: 19, totalCoinCount: 17, favoriteCount: 12
        )
        let root = ZStack {
            Color.black.ignoresSafeArea()
            VideoDetailActionStrip(
                model: model, onFollow: {}, onLike: {}, onCoin: {}, onFavorite: {}
            )
            .environment(\.videoDetailActionButtonStyle, .liquidGlass)
            .environment(\.showsVideoDetailActionCounts, true)
            .environment(\.colorScheme, .dark)
            .environment(\.appThemeTintColor, pink)
            .environment(\.appThemeTintFillColor, pink)
            .environmentObject(deps)
            .environmentObject(deps.sessionStore)
            .environmentObject(deps.libraryStore).environment(deps.libraryStore)
        }
        .tint(pink)

        let host = UIHostingController(rootView: root)
        let frame = CGRect(x: 0, y: 0, width: 390, height: 120)
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = frame
        } else {
            window = UIWindow(frame: frame)
        }
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        host.view.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(250))

        let renderer = UIGraphicsImageRenderer(bounds: frame)
        let image = renderer.image { _ in
            window.drawHierarchy(in: frame, afterScreenUpdates: true)
        }
        guard let cgImage = image.cgImage else {
            XCTFail("无法读取液态玻璃操作栏渲染图像")
            return
        }
        let pixelWidth = cgImage.width
        let pixelHeight = cgImage.height
        let bpp = 4
        let bpr = pixelWidth * bpp
        var rgba = [UInt8](repeating: 0, count: pixelHeight * bpr)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: bpr,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("无法创建 RGBA 采样上下文")
            return
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

        let scale = CGFloat(pixelWidth) / frame.width
        let layout = VideoDetailActionStripLayout(contentWidth: 358)
        let stripMinX = (frame.width - 358) / 2
        let likeMinX = Int((stripMinX + layout.avatarColumnWidth + layout.avatarActionSpacing) * scale)
        let likeMaxX = Int((stripMinX + layout.avatarColumnWidth + layout.avatarActionSpacing + layout.columnWidth) * scale)
        var maxPinkExcess: Double = 0
        var maxNeutralBright: Double = 0
        for py in 0..<pixelHeight {
            for px in max(0, likeMinX)..<min(pixelWidth, likeMaxX) {
                let offset = py * bpr + px * bpp
                let r = Double(rgba[offset]) / 255.0
                let g = Double(rgba[offset + 1]) / 255.0
                let b = Double(rgba[offset + 2]) / 255.0
                maxPinkExcess = max(maxPinkExcess, r - g)
                if abs(r - g) < 0.08 && abs(g - b) < 0.08 {
                    maxNeutralBright = max(maxNeutralBright, (r + g + b) / 3.0)
                }
            }
        }
        XCTAssertLessThan(
            maxPinkExcess, 0.12,
            "未选中态液态玻璃操作按钮图标不得被根视图粉色 tint 染红，实际 R-G=\(maxPinkExcess)")
        XCTAssertGreaterThan(
            maxNeutralBright, 0.70,
            "深色模式下未选中态液态玻璃操作按钮图标应呈现清晰中性白，实际最亮中性像素=\(maxNeutralBright)")
    }
}
