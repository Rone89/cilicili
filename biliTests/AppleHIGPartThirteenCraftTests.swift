import SwiftUI
import UIKit
import XCTest

@testable import bili

final class AppleHIGPartThirteenCraftTests: XCTestCase {
    @MainActor func testCommentHeaderMergesCountIntoComposerCapsuleAndMaintainsSingleRowEqualHeightAcrossDynamicType() {
        XCTAssertEqual(
            CommentComposerAccessPolicy.resolvedComposerPlaceholder(replyCountText: " 1.2万 "),
            "1.2万条评论，加入评论大军……")
        XCTAssertEqual(
            CommentComposerAccessPolicy.resolvedComposerPlaceholder(replyCountText: "328"),
            "328条评论，加入评论大军……")
        XCTAssertEqual(
            CommentComposerAccessPolicy.resolvedComposerPlaceholder(replyCountText: "0"),
            "加入评论大军……")
        XCTAssertEqual(
            CommentComposerAccessPolicy.resolvedComposerPlaceholder(replyCountText: "   "),
            "加入评论大军……")
        XCTAssertEqual(
            CommentComposerAccessPolicy.resolvedComposerPlaceholder(replyCountText: nil),
            "加入评论大军……")
        XCTAssertEqual(
            CommentComposerAccessPolicy.resolvedComposerPlaceholder(
                replyCountText: "1.2万", isInputDisabled: true, disabledPlaceholder: "  UP 主已关闭评论  "),
            "UP 主已关闭评论")

        let sizes: [DynamicTypeSize] = [.xSmall, .small, .large, .xxLarge, .accessibility1]
        for dynamicTypeSize in sizes {
            let composerHost = UIHostingController(
                rootView: CommentComposerTriggerButton(replyCountText: "1.2万", action: {})
                    .dynamicTypeSize(dynamicTypeSize))
            let sortHost = UIHostingController(
                rootView: CommentSortControl(selectedSort: .hot, selectSort: { _ in })
                    .dynamicTypeSize(dynamicTypeSize))
            let headerHost = UIHostingController(
                rootView: CommentHeaderBar(
                    selectedSort: .hot,
                    replyCountText: "1.2万",
                    onOpenCommentComposer: {},
                    selectSort: { _ in }
                ).dynamicTypeSize(dynamicTypeSize))

            let composerSize = composerHost.sizeThatFits(
                in: CGSize(width: 280, height: UIView.layoutFittingExpandedSize.height))
            let sortSize = sortHost.sizeThatFits(
                in: CGSize(width: 440, height: UIView.layoutFittingExpandedSize.height))
            let headerSize = headerHost.sizeThatFits(
                in: CGSize(width: 390, height: UIView.layoutFittingExpandedSize.height))

            XCTAssertGreaterThanOrEqual(composerSize.height, 44)
            XCTAssertEqual(composerSize.height, sortSize.height, accuracy: 0.5)
            XCTAssertEqual(
                headerSize.height, composerSize.height, accuracy: 0.5,
                "CommentHeaderBar should remain single-row without an extra count title line at \(dynamicTypeSize)")
        }
    }

    func testZeroLikeSuppressionContextMenuLabelsAndSecondaryMetaWCAGContrast() {
        XCTAssertNil(CommentLikePresentationPolicy.visibleCountText(for: 0))
        XCTAssertNil(CommentLikePresentationPolicy.visibleCountText(for: -1))
        XCTAssertEqual(CommentLikePresentationPolicy.visibleCountText(for: 1), "1")
        XCTAssertEqual(
            CommentLikePresentationPolicy.visibleCountText(for: 12_500),
            BiliFormatters.compactCount(12_500))
        XCTAssertEqual(CommentLikePresentationPolicy.accessibilityValue(for: 0), "0 个赞")
        XCTAssertEqual(CommentLikePresentationPolicy.accessibilityValue(for: 42), "42 个赞")
        XCTAssertGreaterThanOrEqual(CommentLikePresentationPolicy.minimumHitSize, 44)

        XCTAssertEqual(CommentContextMenuPolicy.saveCommentShareCardTitle, "生成评论分享卡")
        XCTAssertEqual(CommentContextMenuPolicy.saveThreadShareCardTitle, "生成对话链分享卡")

        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        let lightMeta = CommentPalette.secondaryMetaUI.resolvedColor(with: lightTraits)
        let darkMeta = CommentPalette.secondaryMetaUI.resolvedColor(with: darkTraits)

        let lightReplyCardBg = UIColor(red: 234 / 255, green: 234 / 255, blue: 239 / 255, alpha: 1)
        let darkReplyCardBg = UIColor(red: 36 / 255, green: 36 / 255, blue: 41 / 255, alpha: 1)

        XCTAssertGreaterThanOrEqual(contrastRatio(foreground: lightMeta, over: .white), 4.5)
        XCTAssertGreaterThanOrEqual(contrastRatio(foreground: lightMeta, over: lightReplyCardBg), 4.5)
        XCTAssertGreaterThanOrEqual(contrastRatio(foreground: darkMeta, over: .black), 4.5)
        XCTAssertGreaterThanOrEqual(contrastRatio(foreground: darkMeta, over: darkReplyCardBg), 4.5)
    }

    @MainActor func testTimestampCapsuleAddsNonColorPlayGlyphBackgroundAndLeadTapAttribute() throws {
        let attributed = BiliMentionTextRenderer.inlineAttributedString(
            for: "建议直接空降 02:14 看屏幕测试",
            baseColor: .label,
            font: .preferredFont(forTextStyle: .subheadline),
            mentions: [],
            timestampDurationLimitSeconds: 600,
            linkColor: .systemPink)

        XCTAssertTrue(attributed.string.contains("▶\u{FE0E}\u{2009}02:14"))

        var leadURL: URL?
        var leadHasBackground = false
        attributed.enumerateAttribute(.biliTimestampLeadURL, in: NSRange(location: 0, length: attributed.length)) {
            value, range, _ in
            if let url = value as? URL {
                leadURL = url
                leadHasBackground = attributed.attribute(.backgroundColor, at: range.location, effectiveRange: nil) != nil
            }
        }

        var digitURL: URL?
        var digitHasBackground = false
        attributed.enumerateAttribute(.biliMentionURL, in: NSRange(location: 0, length: attributed.length)) {
            value, range, _ in
            if let url = value as? URL {
                let text = (attributed.string as NSString).substring(with: range)
                if text == "02:14" {
                    digitURL = url
                    digitHasBackground =
                        attributed.attribute(.backgroundColor, at: range.location, effectiveRange: nil) != nil
                }
            }
        }

        let resolvedLeadURL = try XCTUnwrap(leadURL)
        let resolvedDigitURL = try XCTUnwrap(digitURL)
        XCTAssertEqual(resolvedLeadURL, resolvedDigitURL)
        XCTAssertTrue(leadHasBackground)
        XCTAssertTrue(digitHasBackground)
        XCTAssertEqual(BiliCommentTimestampExtractor.parseLinkURL(resolvedDigitURL)?.seconds, 134)
    }

    func testReplyPreviewCardMetricsAndSecondaryThreadDockedComposerPolicy() {
        XCTAssertEqual(CommentReplyPreviewContainerMetrics.cornerRadius, 12)
        XCTAssertGreaterThanOrEqual(CommentReplyPreviewContainerMetrics.minimumHitHeight, 44)
        XCTAssertGreaterThanOrEqual(CommentInlineActionLabel.minimumHitHeight, 44)

        XCTAssertGreaterThanOrEqual(CommentThreadDockedComposerPolicy.minHeight, 44)
        XCTAssertEqual(
            CommentThreadDockedComposerPolicy.placeholder(rootAuthorName: " 极客湾Geekerwan "),
            "回复 @极客湾Geekerwan…")
        XCTAssertEqual(
            CommentThreadDockedComposerPolicy.placeholder(rootAuthorName: "   "),
            "回复主评论…")
        XCTAssertEqual(
            CommentThreadDockedComposerPolicy.placeholder(
                rootAuthorName: "极客湾Geekerwan",
                isInputDisabled: true,
                disabledPlaceholder: "UP 主精选评论"),
            "UP 主精选评论")
    }

    private func contrastRatio(foreground: UIColor, over background: UIColor) -> CGFloat {
        var fr: CGFloat = 0, fg: CGFloat = 0, fb: CGFloat = 0, fa: CGFloat = 0
        var br: CGFloat = 0, bg: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
        foreground.getRed(&fr, green: &fg, blue: &fb, alpha: &fa)
        background.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        let cr = fr * fa + br * (1 - fa)
        let cg = fg * fa + bg * (1 - fa)
        let cb = fb * fa + bb * (1 - fa)
        let l1 = relativeLuminance(r: cr, g: cg, b: cb)
        let l2 = relativeLuminance(r: br, g: bg, b: bb)
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    private func relativeLuminance(r: CGFloat, g: CGFloat, b: CGFloat) -> CGFloat {
        func linearize(_ c: CGFloat) -> CGFloat {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }
}
