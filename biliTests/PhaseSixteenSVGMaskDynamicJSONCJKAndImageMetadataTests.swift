import CoreGraphics
import UIKit
import XCTest

@testable import bili

final class PhaseSixteenSVGMaskDynamicJSONCJKAndImageMetadataTests: XCTestCase {
    func testStreamingSVGMaskParserHandlesAllCommandsChainedNumbersTransformsAndFullOpaqueDetection() throws {
        // Full-opaque rectangle should be detected via O(1) stack margin tracking without vertex array.
        let fullOpaqueSVG = """
        <svg viewBox="0 0 320 180"><path d="M0 0 H320 V180 H0 Z"/></svg>
        """
        let fullOpaque = try XCTUnwrap(DanmakuSVGMaskParser.parse(svg: fullOpaqueSVG))
        XCTAssertEqual(fullOpaque.viewBox, CGSize(width: 320, height: 180))
        XCTAssertTrue(fullOpaque.isFullOpaque)
        XCTAssertEqual(fullOpaque.path.boundingBoxOfPath.width, 320, accuracy: 0.5)
        XCTAssertEqual(fullOpaque.path.boundingBoxOfPath.height, 180, accuracy: 0.5)

        // Potrace-style curves with group translate+scale, chained negative/decimal numbers, and scientific notation.
        let potraceSVG = """
        <svg width="320px" height="180px">
          <g transform="translate(0, 180) scale(0.1, -0.1)">
            <PATH D="M100 100 c50-20 1.5e2 .5 200 100 s50 50 100 0 q25-25 50 0 t50 0 l10.5.5 h20 v-30 z"/>
          </g>
        </svg>
        """
        let curved = try XCTUnwrap(DanmakuSVGMaskParser.parse(svg: potraceSVG))
        XCTAssertEqual(curved.viewBox, CGSize(width: 320, height: 180))
        XCTAssertFalse(curved.isFullOpaque)
        XCTAssertGreaterThan(curved.path.boundingBoxOfPath.width, 20)
        XCTAssertGreaterThan(curved.path.boundingBoxOfPath.height, 5)

        // Malformed path with trailing junk / single coordinate terminates cleanly without looping.
        let malformedSVG = #"<svg viewBox="0 0 100 100"><path d="M 10 20 L ; M 5"/></svg>"#
        let malformed = try XCTUnwrap(DanmakuSVGMaskParser.parse(svg: malformedSVG))
        XCTAssertFalse(malformed.isFullOpaque)
    }

    func testDynamicJSONValueFrequencyOrderedDecoderMatchesAllJSONTypesExactly() throws {
        let json = """
        {
          "str": "中文内容🔥",
          "empty": "",
          "zero": 0,
          "one": 1,
          "neg": -42,
          "dbl": 3.14159,
          "t": true,
          "f": false,
          "n": null,
          "emptyArr": [],
          "emptyObj": {},
          "arr": [1, "a", true, false, null, 2.5, {"inner": "ok"}],
          "obj": {"nested": [false, 0, "v", null]}
        }
        """
        let decoded = try JSONDecoder.bili.decode(DynamicJSONValue.self, from: Data(json.utf8))
        guard case .object(let root) = decoded else {
            XCTFail("Expected object root")
            return
        }
        XCTAssertEqual(root["str"], .string("中文内容🔥"))
        XCTAssertEqual(root["empty"], .string(""))
        XCTAssertEqual(root["zero"], .number("0"))
        XCTAssertEqual(root["one"], .number("1"))
        XCTAssertEqual(root["neg"], .number("-42"))
        XCTAssertEqual(root["dbl"], .number("3.142"))
        XCTAssertEqual(root["t"], .bool(true))
        XCTAssertEqual(root["f"], .bool(false))
        XCTAssertEqual(root["n"], .null)
        XCTAssertEqual(root["emptyArr"], .array([]))
        XCTAssertEqual(root["emptyObj"], .object([:]))
        XCTAssertEqual(
            root["arr"],
            .array([.number("1"), .string("a"), .bool(true), .bool(false), .null, .number("2.500"), .object(["inner": .string("ok")])])
        )
        XCTAssertEqual(root["obj"], .object(["nested": .array([.bool(false), .number("0"), .string("v"), .null])]))
    }

    func testByteLevelCJKDetectionMatchesUnicodeScalarReferenceExhaustively() {
        func referenceCJK(_ string: String) -> Bool {
            string.unicodeScalars.contains { scalar in
                switch scalar.value {
                case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2A6DF, 0x2A700...0x2B73F,
                    0x2B740...0x2B81F, 0x2B820...0x2CEAF, 0x3040...0x309F, 0x30A0...0x30FF, 0xAC00...0xD7AF:
                    true
                default: false
                }
            }
        }

        let boundaryScalars: [UInt32] = [
            0x0020, 0x0041, 0x007F, 0x0080, 0x00E9, 0x07FF, 0x0800,
            0x303F, 0x3040, 0x309F, 0x30A0, 0x30FF, 0x3100,
            0x33FF, 0x3400, 0x3FFF, 0x4000, 0x4DBF, 0x4DC0,
            0x4DFF, 0x4E00, 0x4FFF, 0x5000, 0x9FFF, 0xA000,
            0xABFF, 0xAC00, 0xAFFF, 0xB000, 0xCFFF, 0xD000, 0xD7AF, 0xD7B0,
            0xF8FF, 0xF900, 0xFAFF, 0xFB00,
            0x1F600, 0x1FFFF, 0x20000, 0x2A6DF, 0x2A6E0, 0x2A700, 0x2B73F, 0x2B740, 0x2B81F, 0x2B820, 0x2CEAF, 0x2CEB0,
        ]
        for codepoint in boundaryScalars {
            guard let scalar = UnicodeScalar(codepoint) else { continue }
            let single = String(scalar)
            XCTAssertEqual(
                single.prefersCharacterWrappingForCJKText, referenceCJK(single),
                String(format: "Mismatch at U+%04X", codepoint)
            )
            let prefixed = "ASCII_123_" + single
            XCTAssertEqual(
                prefixed.prefersCharacterWrappingForCJKText, referenceCJK(prefixed),
                String(format: "Prefixed mismatch at U+%04X", codepoint)
            )
        }
        XCTAssertFalse("".prefersCharacterWrappingForCJKText)
        XCTAssertFalse("Apple SwiftUI 2026 🚀".prefersCharacterWrappingForCJKText)
        XCTAssertTrue("哔哩哔哩干杯".prefersCharacterWrappingForCJKText)
    }

    @MainActor func testInlineTextExpansionZeroAllocWhitespaceAndAttachmentFastPath() throws {
        InlineTextExpansion.clearCache()
        let font = UIFont.systemFont(ofSize: 15)
        let shortText = NSAttributedString(string: "简短评论", attributes: [.font: font])
        XCTAssertNil(InlineTextExpansion.preview(shortText, width: 320, lineLimit: 3, tint: .systemBlue))

        let longBody = String(repeating: "这是一条包含空格 与表情🔥以及全角空格\u{3000}的长评论正文内容，", count: 14)
        let longText = NSAttributedString(string: longBody, attributes: [.font: font])
        let collapsed = try XCTUnwrap(
            InlineTextExpansion.preview(longText, width: 260, lineLimit: 2, tint: .systemBlue, cacheKey: "p16-long")
        )
        XCTAssertTrue(collapsed.string.hasSuffix("… 展开"))
        XCTAssertLessThan(collapsed.length, longText.length)

        // Text with inline attachment must not mistakenly skip TextKit when overflowing.
        let withAttachment = NSMutableAttributedString(string: "前缀", attributes: [.font: font])
        let attachment = NSTextAttachment()
        attachment.bounds = CGRect(x: 0, y: 0, width: 120, height: 40)
        for _ in 0..<8 { withAttachment.append(NSAttributedString(attachment: attachment)) }
        let collapsedAttachment = InlineTextExpansion.preview(
            withAttachment, width: 200, lineLimit: 1, tint: .systemBlue, cacheKey: "p16-att"
        )
        XCTAssertNotNil(collapsedAttachment)
    }

    func testDanmakuCacheKeyAndRemoteImageSourcePixelSizesZeroBoxingStore() {
        let item = DanmakuItem(
            id: "dm-1", time: 1.5, mode: 1, fontSize: 25, color: 0xFFFFFF, colorful: 1, text: "前方高能",
            isSelfSent: true, mergedCount: 3)
        let settings = DanmakuSettings.default
        let key = DanmakuSynchronizedLayerView.cacheKey(for: item, viewportWidth: 440, settings: settings, scale: 3)
        XCTAssertTrue(key.hasPrefix("前方高能|16777215|25|1|0|"))
        XCTAssertTrue(key.contains("|s300|c1|self|x3"))

        let store = RemoteImageDecodedMemoryStore()
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4))
        let image = renderer.image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        let identity = "https://i0.hdslb.com/bfs/archive/p16-size-test.jpg"
        store.store(image, forCacheKey: "\(identity)#px=480", identity: identity, sourcePixelSize: CGSize(width: 1280, height: 720))
        XCTAssertEqual(store.sourcePixelSize(forIdentity: identity), CGSize(width: 1280, height: 720))
        _ = store.clear()
        XCTAssertEqual(store.sourcePixelSize(forIdentity: identity), CGSize(width: 1280, height: 720))
    }
}
