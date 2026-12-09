import CoreText
import SwiftUI
import UIKit
import XCTest

@testable import bili

@MainActor
final class SheetAppearanceAndTitleWrapTests: XCTestCase {
    func testAppSheetAppearancePolicyPrioritizesManualModeAndContentColorScheme() {
        XCTAssertEqual(
            AppSheetAppearancePolicy.resolvedColorScheme(appContentColorScheme: .light, inheritedColorScheme: .dark),
            .light
        )
        XCTAssertEqual(
            AppSheetAppearancePolicy.resolvedColorScheme(appContentColorScheme: .dark, inheritedColorScheme: .light),
            .dark
        )
        XCTAssertEqual(
            AppSheetAppearancePolicy.resolvedColorScheme(appContentColorScheme: nil, inheritedColorScheme: .light),
            .light
        )
        XCTAssertEqual(
            AppSheetAppearancePolicy.resolvedColorScheme(
                appearanceMode: .light, appContentColorScheme: .dark, inheritedColorScheme: .dark),
            .light
        )
        XCTAssertEqual(
            AppSheetAppearancePolicy.resolvedColorScheme(
                appearanceMode: .dark, appContentColorScheme: .light, inheritedColorScheme: .light),
            .dark
        )
        XCTAssertEqual(
            AppSheetAppearancePolicy.resolvedColorScheme(
                appearanceMode: .system, appContentColorScheme: .light, inheritedColorScheme: .dark),
            .light
        )
        XCTAssertEqual(AppSheetAppearancePolicy.userInterfaceStyle(for: .light), .light)
        XCTAssertEqual(AppSheetAppearancePolicy.userInterfaceStyle(for: .dark), .dark)
    }

    func testPresentedVideoSheetEnforcesLightAppearanceWhenRootWindowUsesDarkStatusBarOverride() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let context = AppVideoSheetContext(
            adaptiveMode: .compactStacked,
            horizontalSizeClassIsRegular: false,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: 402,
            containerHeight: 874,
            playerBottomY: 280,
            playerCenterX: 201,
            videoAspectRatio: 16.0 / 9.0,
            bottomSafeAreaInset: 34,
            isDuoDisplay: false
        )

        let root = Color.white
            .appFullWidthVideoSheet(
                isPresented: .constant(true),
                context: context,
                kind: .mediumOrLarge
            ) {
                NavigationStack {
                    Text("播放设置")
                        .appNativeSheetRootChrome(title: "播放设置") {}
                }
            }
            .environment(\.colorScheme, .light)
            .environment(\.appContentColorScheme, .light)

        let host = UIHostingController(rootView: root)
        let window = UIWindow(windowScene: scene)
        // 复现浅色播放页为保顶部状态栏白字而在根窗口设置的 .dark 覆写
        window.overrideUserInterfaceStyle = .dark
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }

        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline {
            if let presented = host.presentedViewController,
               presented.overrideUserInterfaceStyle == .light,
               presented.presentationController?.containerView?.overrideUserInterfaceStyle == .light
            {
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }

        let presented = try XCTUnwrap(host.presentedViewController, "应成功弹出视频弹窗")
        XCTAssertEqual(
            presented.overrideUserInterfaceStyle,
            .light,
            "浅色模式下即使根窗口为 .dark，弹窗宿主 VC 也必须强制同步为 .light"
        )
        XCTAssertEqual(
            presented.traitCollection.userInterfaceStyle,
            .light,
            "弹窗内部 UIKit traitCollection 必须解析为浅色"
        )
        if let containerView = presented.presentationController?.containerView {
            XCTAssertEqual(
                containerView.overrideUserInterfaceStyle,
                .light,
                "UISheetPresentationController 容器视图也必须同步为 .light，避免深色毛玻璃底板"
            )
        }
    }

    func testDynamicAndDetailVideoTitlesUseUIKitLabelWithCJKLineBreakAndLightModeSync() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let sampleTitle = "隆重推出 Nano Banana 3，重塑你的图像创作与编辑方式"
        let root = VStack(alignment: .leading, spacing: 12) {
            DynamicVideoTitleText(sampleTitle, style: .feed, lineLimit: 2)
            PlaybackDetailTitleText(text: sampleTitle, lineLimit: nil, lineSpacing: 2)
        }
        .frame(width: 366, alignment: .leading)
        .environment(\.colorScheme, .light)

        let host = UIHostingController(rootView: root)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .dark
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 260)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await Task.sleep(for: .milliseconds(120))
        host.view.layoutIfNeeded()

        let labels = collectUILabels(in: host.view).filter { $0.text == sampleTitle }
        XCTAssertEqual(labels.count, 2, "DynamicVideoTitleText 与 PlaybackDetailTitleText 均应使用 UILabel 承载标题")
        for label in labels {
            XCTAssertEqual(label.lineBreakStrategy, [], "含中文标题必须禁用 pushOut / 中文分词提前换行")
            XCTAssertEqual(
                label.overrideUserInterfaceStyle,
                .light,
                "浅色页面在窗口级 .dark 覆写下，UILabel 必须显式同步 .light 防止浅色背景白字"
            )
        }
        XCTAssertEqual(labels[0].numberOfLines, 2)
        XCTAssertEqual(labels[0].lineBreakMode, .byTruncatingTail)
        XCTAssertEqual(labels[1].numberOfLines, 0, "详情页展开标题 lineLimit == nil 时应允许自然多行")
        XCTAssertEqual(labels[1].lineBreakMode, .byWordWrapping)
    }

    func testCJKTitlePacksFirstLineWithoutPrematureWordPushOutWhilePreservingEnglishWords() throws {
        let font = FeedTypography.titleUIFont
        let titles = [
            "隆重推出 Nano Banana 3，重塑你的图像创作与编辑方式",
            "以太辛流：用物理AI推演极端工况【B站AI创造公开赛】",
            "职场新路子｜让 Gemini 搞定枯燥数据，市场人只负责拍板和灵感",
        ]

        // 构造恰好能放下「前部 + 编辑」但略放不下整句的宽度，验证不会因中文分词或 pushOut 把「编辑」提前推到第二行
        let targetPrefix = "隆重推出 Nano Banana 3，重塑你的图像创作与编辑"
        let prefixWidth = ceil((targetPrefix as NSString).size(withAttributes: [.font: font]).width) + 2

        let compactLines = renderedLines(
            for: titles[0], font: font, width: prefixWidth,
            lineBreakStrategy: StableVideoTitleText.lineBreakStrategy(for: titles[0]))
        let standardPushOutLines = renderedLines(
            for: titles[0], font: font, width: prefixWidth,
            lineBreakStrategy: .pushOut)

        XCTAssertEqual(compactLines.count, 2)
        XCTAssertTrue(
            compactLines[0].hasSuffix("编辑"),
            "禁用中文分词与 pushOut 后，第一行应自然排满至「编辑」，实际第一行：\(compactLines[0])（对比 pushOut 第一行：\(standardPushOutLines.first ?? "")）"
        )

        // 验证纯英文及中英混排中英文单词不被从中间劈断
        let englishTitle = "Build Native SwiftUI Interfaces Quickly"
        XCTAssertEqual(StableVideoTitleText.lineBreakStrategy(for: englishTitle), .standard)
        let mixedLines = renderedLines(
            for: titles[2], font: font, width: 220,
            lineBreakStrategy: StableVideoTitleText.lineBreakStrategy(for: titles[2]))
        let joinedWithoutLineBreaks = mixedLines.joined(separator: "\n")
        XCTAssertTrue(
            joinedWithoutLineBreaks.contains("Gemini"),
            "方案 1 必须保持英文单词 Gemini 完整不被从中间截断，实际分行：\(mixedLines)"
        )
    }

    private func collectUILabels(in view: UIView) -> [UILabel] {
        var result: [UILabel] = []
        if let label = view as? UILabel { result.append(label) }
        for subview in view.subviews {
            result.append(contentsOf: collectUILabels(in: subview))
        }
        return result
    }

    private func renderedLines(
        for text: String,
        font: UIFont,
        width: CGFloat,
        lineBreakStrategy: NSParagraphStyle.LineBreakStrategy
    ) -> [String] {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byWordWrapping
        paragraphStyle.lineBreakStrategy = lineBreakStrategy
        paragraphStyle.alignment = .natural
        paragraphStyle.hyphenationFactor = 0
        let attributed = NSAttributedString(
            string: text,
            attributes: [.font: font, .paragraphStyle: paragraphStyle]
        )
        let storage = NSTextStorage(attributedString: attributed)
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        layoutManager.ensureLayout(for: container)

        var lines: [String] = []
        let nsText = text as NSString
        layoutManager.enumerateLineFragments(
            forGlyphRange: NSRange(location: 0, length: layoutManager.numberOfGlyphs)
        ) { _, _, _, glyphRange, _ in
            let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            lines.append(nsText.substring(with: charRange))
        }
        return lines
    }
}
