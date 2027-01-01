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

    func testDynamicAndDetailVideoTitlesUseTextKit1ViewWithCJKLineBreakAndLightModeSync() async throws {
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

        let titleViews = collectTitleViews(in: host.view).filter { $0.text == sampleTitle }
        XCTAssertEqual(titleViews.count, 2, "DynamicVideoTitleText 与 PlaybackDetailTitleText 均应使用 StableTitleTextKitView 承载标题")
        for view in titleViews {
            XCTAssertEqual(view.lineBreakStrategy, [], "含中文标题必须禁用 pushOut / 中文分词提前换行")
            XCTAssertEqual(
                view.overrideUserInterfaceStyle,
                .light,
                "浅色页面在窗口级 .dark 覆写下，标题视图必须显式同步 .light 防止浅色背景白字"
            )
            var white: CGFloat = 1
            var alpha: CGFloat = 0
            view.resolvedForegroundColor.getWhite(&white, alpha: &alpha)
            XCTAssertLessThan(white, 0.25, "浅色标题解析后的文字色应为深色，避免白底白字")
            XCTAssertGreaterThan(alpha, 0.9)
        }
        XCTAssertEqual(titleViews[0].numberOfLines, 2)
        XCTAssertEqual(titleViews[0].lineBreakMode, .byTruncatingTail)
        XCTAssertEqual(titleViews[1].numberOfLines, 0, "详情页展开标题 lineLimit == nil 时应允许自然多行")
        XCTAssertEqual(titleViews[1].lineBreakMode, .byWordWrapping)
    }

    func testDynamicVideoTitleAvoidsPrematureCJKPushOutAndPreservesEllipsisAndEnglishWords() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let reportedTitle = "麻枝准《AIR》神尾 观铃角色曲「夏影」百万级录音棚试听"
        let longTitle = "麻枝准《AIR》神尾 观铃角色曲「夏影」百万级录音棚试听现场版无损音质超清重制纪念版，欢迎大家点赞投币收藏"
        let mixedTitle = "为什么 Apple Intelligence 在 iPhone 18 Pro Max 上这么强"
        let punctuationTitle = "如何评价最新的摄影旗舰手机？其实真机体验非常惊艳！"

        let root = VStack(alignment: .leading, spacing: 12) {
            DynamicVideoTitleText(reportedTitle, style: .feed, lineLimit: 2)
                .frame(width: 408, alignment: .leading)
            DynamicVideoTitleText(longTitle, style: .feed, lineLimit: 2)
                .frame(width: 408, alignment: .leading)
            DynamicVideoTitleText(mixedTitle, style: .feed, lineLimit: 2)
                .frame(width: 200, alignment: .leading)
            DynamicVideoTitleText(punctuationTitle, style: .feed, lineLimit: 2)
                .frame(width: 210, alignment: .leading)
        }
        .environment(\.colorScheme, .dark)

        let host = UIHostingController(rootView: root)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 440, height: 420)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await Task.sleep(for: .milliseconds(120))
        host.view.layoutIfNeeded()

        let views = collectTitleViews(in: host.view)
        let reportedView = try XCTUnwrap(views.first { $0.text == reportedTitle })
        let longView = try XCTUnwrap(views.first { $0.text == longTitle })
        let mixedView = try XCTUnwrap(views.first { $0.text == mixedTitle })
        let punctuationView = try XCTUnwrap(views.first { $0.text == punctuationTitle })

        // 1. 复现截图原句：408pt 宽度下第一行必须自然排满到「录音棚」，不得提前把「录音棚试听」5 字整段推到第二行
        let lines408 = reportedView.renderedLines(fittingWidth: 408)
        XCTAssertEqual(
            lines408,
            ["麻枝准《AIR》神尾 观铃角色曲「夏影」百万级录音棚", "试听"],
            "TextKit 1 应在 408pt 下将第一行排满至「录音棚」，而非受 TextKit 2 避短尾行影响提前在「百万级」断行"
        )
        XCTAssertFalse(reportedView.isTruncated(fittingWidth: 408))

        // 像素级验证：实际绘制出的第一行右边界应接近 408pt（>= 385pt，原 UILabel 停在 345pt）
        let paintedLine1MaxX = renderedLine1RightmostX(in: reportedView)
        XCTAssertGreaterThanOrEqual(
            paintedLine1MaxX,
            385,
            "实际渲染首行最右可见像素应至少到达 385pt（实际：\(paintedLine1MaxX)pt）"
        )

        // 422pt 下应进一步排到「试」，不因 1 字尾行把整词推下（兼容 iOS 26/27 PingFang 字宽微差）
        XCTAssertEqual(
            reportedView.renderedLines(fittingWidth: 422),
            ["麻枝准《AIR》神尾 观铃角色曲「夏影」百万级录音棚试", "听"]
        )

        // 2. 超长两行标题必须触发尾部省略号截断，且限制为两行
        XCTAssertEqual(longView.renderedLines(fittingWidth: 408).count, 2)
        XCTAssertTrue(longView.isTruncated(fittingWidth: 408), "超出两行的标题必须显示尾部省略号截断")

        // 3. 中英混排英文单词必须保持完整，不从单词中间劈断
        let mixedLines = mixedView.renderedLines(fittingWidth: 200)
        XCTAssertTrue(
            mixedLines.joined(separator: "\n").contains("Intelligence"),
            "中英混排时英文单词 Intelligence 必须完整保留，实际分行：\(mixedLines)"
        )

        // 4. 中文标点避头尾：行首不应出现孤立问号「？」
        let punctuationLines = punctuationView.renderedLines(fittingWidth: 210)
        XCTAssertEqual(punctuationLines.count, 2)
        XCTAssertFalse(
            punctuationLines[1].hasPrefix("？"),
            "第二行行首不应出现中文问号，实际分行：\(punctuationLines)"
        )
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

    private func collectTitleViews(in view: UIView) -> [StableTitleTextKitView] {
        var result: [StableTitleTextKitView] = []
        if let titleView = view as? StableTitleTextKitView { result.append(titleView) }
        for subview in view.subviews {
            result.append(contentsOf: collectTitleViews(in: subview))
        }
        return result
    }

    private func renderedLine1RightmostX(in view: StableTitleTextKitView) -> CGFloat {
        let size = view.bounds.size
        guard size.width > 1, size.height > 1 else { return 0 }
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            view.layer.render(in: ctx.cgContext)
        }
        guard let cgImage = image.cgImage else { return 0 }
        let width = cgImage.width
        let height = cgImage.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let bitmapContext = CGContext(
            data: &rgba,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0 }
        bitmapContext.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        let midY = height / 2
        var maxX = 0
        for y in 0..<midY {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                if rgba[offset] > 100 || rgba[offset + 1] > 100 || rgba[offset + 2] > 100 {
                    if x > maxX { maxX = x }
                }
            }
        }
        return CGFloat(maxX) / image.scale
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
