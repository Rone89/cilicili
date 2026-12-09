import SwiftUI
import UIKit
import XCTest

@testable import bili

@MainActor final class PhaseTenImagePipelinePlayerAndDanmakuOptimizationTests: XCTestCase {
    func testCachedRemoteImageResolveUniquePairAndCacheIdentityMatchByteForByte() throws {
        let u1 = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/archive/a.jpg@672w_378h.avif"))
        let u2 = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/archive/a.jpg"))

        XCTAssertEqual(CachedRemoteImage<EmptyView, EmptyView>.resolveUniquePair(url: nil, fallbackURL: nil), [])
        XCTAssertEqual(CachedRemoteImage<EmptyView, EmptyView>.resolveUniquePair(url: u1, fallbackURL: nil), [u1])
        XCTAssertEqual(CachedRemoteImage<EmptyView, EmptyView>.resolveUniquePair(url: nil, fallbackURL: u2), [u2])
        XCTAssertEqual(CachedRemoteImage<EmptyView, EmptyView>.resolveUniquePair(url: u1, fallbackURL: u1), [u1])
        XCTAssertEqual(CachedRemoteImage<EmptyView, EmptyView>.resolveUniquePair(url: u1, fallbackURL: u2), [u1, u2])

        for urls in [[], [u1], [u1, u2]] {
            let actual = CachedRemoteImage<EmptyView, EmptyView>.makeCacheIdentity(
                urls: urls, targetPixelSize: 480, scale: 3, cachePolicy: .standard)
            let expected = "\(urls.map(\.absoluteString).joined(separator: "|"))|480|\(CGFloat(3))|\(RemoteImageCachePolicy.standard)"
            XCTAssertEqual(actual, expected)
        }
    }

    func testCachedRemoteImageSyncMemoryFastPathHitsDisplayAndDecodedCaches() throws {
        let url = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/archive/phase10-sync-hit-\(UUID().uuidString).jpg"))
        let identity = CachedRemoteImage<EmptyView, EmptyView>.makeCacheIdentity(
            urls: [url], targetPixelSize: 120, scale: 1, cachePolicy: .standard)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        let testImage = renderer.image { ctx in
            UIColor.systemPink.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }

        RemoteImageDisplayMemoryCache.shared.clear()
        _ = RemoteImageDecodedMemoryStore.shared.clear()
        defer {
            RemoteImageDisplayMemoryCache.shared.clear()
            _ = RemoteImageDecodedMemoryStore.shared.clear()
        }

        XCTAssertNil(
            CachedRemoteImage<EmptyView, EmptyView>.syncMemoryCachedImage(
                urls: [url], identity: identity, scale: 1, targetPixelSize: 120, cachePolicy: .standard,
                displayCachePolicy: .retained))

        RemoteImageDisplayMemoryCache.shared.store(testImage, for: identity)
        XCTAssertNotNil(
            CachedRemoteImage<EmptyView, EmptyView>.syncMemoryCachedImage(
                urls: [url], identity: identity, scale: 1, targetPixelSize: 120, cachePolicy: .standard,
                displayCachePolicy: .retained))
        XCTAssertNil(
            CachedRemoteImage<EmptyView, EmptyView>.syncMemoryCachedImage(
                urls: [url], identity: identity, scale: 1, targetPixelSize: 120,
                cachePolicy: .reloadIgnoringLocalCacheData, displayCachePolicy: .retained))

        RemoteImageDisplayMemoryCache.shared.clear()
        let decodedKey = RemoteImageDecodedMemoryStore.cacheKeyString(
            for: url, scale: 1, targetPixelSize: 120, decodePolicy: .standard)
        RemoteImageDecodedMemoryStore.shared.store(
            testImage, forCacheKey: decodedKey, identity: url.absoluteString.biliImageCacheIdentityURLString(),
            sourcePixelSize: CGSize(width: 8, height: 8))
        XCTAssertNotNil(
            CachedRemoteImage<EmptyView, EmptyView>.syncMemoryCachedImage(
                urls: [url], identity: identity, scale: 1, targetPixelSize: 120, cachePolicy: .standard,
                displayCachePolicy: .retained))
    }

    func testAvatarRemoteImageURLCacheMemoizesAndTracksClarityPreset() {
        AvatarRemoteImageURLCache.clear()
        defer { AvatarRemoteImageURLCache.clear() }
        let raw = "//i0.hdslb.com/bfs/face/phase10-avatar.jpg"
        let first = AvatarRemoteImageURLCache.resolve(urlString: raw, pixelSize: 96, clarityPreset: .automatic)
        let second = AvatarRemoteImageURLCache.resolve(urlString: raw, pixelSize: 96, clarityPreset: .automatic)
        let third = AvatarRemoteImageURLCache.resolve(urlString: raw, pixelSize: 96, clarityPreset: .automatic)
        XCTAssertEqual(first, second)
        XCTAssertEqual(second, third)
        XCTAssertEqual(AvatarRemoteImageURLCache.missCountForTesting, 1)
        XCTAssertEqual(first.sourceURL?.absoluteString, "https://i0.hdslb.com/bfs/face/phase10-avatar.jpg")
        XCTAssertTrue(first.thumbnailURL?.absoluteString.contains("96w_96h") == true)

        let dataSaver = AvatarRemoteImageURLCache.resolve(urlString: raw, pixelSize: 96, clarityPreset: .dataSaver)
        XCTAssertEqual(AvatarRemoteImageURLCache.missCountForTesting, 2)
        XCTAssertEqual(dataSaver.sourceURL, first.sourceURL)
    }

    func testDanmakuDuplicateMergerAndProtobufTrimFastPathsPreserveSemantics() {
        XCTAssertEqual(DanmakuDuplicateMerger.normalizedMergeKey(for: "前方高能！！！"), "前方高能")
        XCTAssertEqual(DanmakuDuplicateMerger.normalizedMergeKey(for: "  HAHAHA  "), "hahaha")
        XCTAssertEqual(DanmakuDuplicateMerger.normalizedMergeKey(for: "哈哈哈哈哈"), "哈哈哈")
        XCTAssertEqual(DanmakuDuplicateMerger.normalizedMergeKey(for: "2333333"), "233")
        XCTAssertEqual(DanmakuDuplicateMerger.normalizedMergeKey(for: "6666666"), "666")
        XCTAssertEqual(DanmakuDuplicateMerger.normalizedMergeKey(for: "123456"), "123456")
        XCTAssertEqual(DanmakuDuplicateMerger.normalizedMergeKey(for: "a   \t b"), "a b")
        XCTAssertEqual(DanmakuDuplicateMerger.normalizedMergeKey(for: "   "), "")

        XCTAssertEqual(DanmakuSegmentProtobufParser.trimWhitespaceZeroBridge("纯弹幕"), "纯弹幕")
        XCTAssertEqual(DanmakuSegmentProtobufParser.trimWhitespaceZeroBridge("  \t 弹幕 \n "), "弹幕")
        XCTAssertEqual(DanmakuSegmentProtobufParser.trimWhitespaceZeroBridge("\u{3000}全角空白\u{3000}"), "全角空白")
        XCTAssertNil(DanmakuSegmentProtobufParser.trimWhitespaceZeroBridge(" \t\r\n "))
    }

    func testZeroRegexBVIDAndNetworkMetricsExtractorsMatchEdgeCases() throws {
        XCTAssertEqual(BiliVideoID.extractBVID(from: "https://www.bilibili.com/video/BV1xx411c7mD?p=1"), "BV1xx411c7mD")
        XCTAssertNil(BiliVideoID.extractBVID(from: "xBV1xx411c7mD"))
        XCTAssertNil(BiliVideoID.extractBVID(from: "BV1xx411c7mD9"))
        XCTAssertNil(BiliVideoID.extractBVID(from: "BV10OIl411c7m"))  // invalid Base58 chars 0/O/I/l
        XCTAssertEqual(BiliVideoID.extractBVID(from: "bad BV1000000000 good BV1xx411c7mD!"), "BV1xx411c7mD")

        let queryURL = try XCTUnwrap(URL(string: "https://api.bilibili.com/x/web-interface/view?aid=1&bvid=BV1xx411c7mD"))
        XCTAssertEqual(BiliNetworkMetricsRecorder.metricsID(for: queryURL), "BV1xx411c7mD")

        let pathURL = try XCTUnwrap(URL(string: "https://www.bilibili.com/BV/video/BV1ab2345678?spm=1"))
        XCTAssertEqual(BiliNetworkMetricsRecorder.metricsID(for: pathURL), "BV1ab2345678")

        let unrelatedURL = try XCTUnwrap(URL(string: "https://api.bilibili.com/x/v2/feed/index"))
        XCTAssertNil(BiliNetworkMetricsRecorder.metricsID(for: unrelatedURL))
    }

    func testDanmakuCoreTextGlyphPrewarmProducesValidBitmapsForAllStyles() async {
        DanmakuSharedTextGlyphCache.removeAll()
        let items = [
            DanmakuItem(id: "p10-1", time: 1.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "普通白色弹幕"),
            DanmakuItem(id: "p10-2", time: 1.5, mode: 1, fontSize: 25, color: 0x050505, text: "深色描边弹幕"),
            DanmakuItem(id: "p10-3", time: 2.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "前方高能", mergedCount: 6),
            DanmakuItem(id: "p10-4", time: 2.5, mode: 1, fontSize: 25, color: 0xFB7299, text: "我发的弹幕", isSelfSent: true),
            DanmakuItem(id: "p10-5", time: 3.0, mode: 1, fontSize: 25, color: 0xFFFFFF, colorful: 60001, text: "渐变大会员弹幕"),
        ]
        let settings = DanmakuSettings.default
        DanmakuSharedTextGlyphCache.prewarmPlainLiveItems(items, settings: settings)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let viewportWidth = max(scene?.screen.bounds.width ?? 430, 1)
        let scale = max(scene?.screen.scale ?? 3, 1)
        let lastKey = DanmakuSynchronizedLayerView.cacheKey(
            for: items[items.count - 1], viewportWidth: viewportWidth, settings: settings.normalized, scale: scale)
        for _ in 0..<80 where DanmakuSharedTextGlyphCache.cachedGlyphDimensionsForTesting(forKey: lastKey) == nil {
            try? await Task.sleep(for: .milliseconds(25))
        }
        for item in items {
            let key = DanmakuSynchronizedLayerView.cacheKey(
                for: item, viewportWidth: viewportWidth, settings: settings.normalized, scale: scale)
            let cached = DanmakuSharedTextGlyphCache.cachedGlyphDimensionsForTesting(forKey: key)
            XCTAssertNotNil(cached, "Expected prewarmed glyph for \(item.id)")
            if let cached {
                XCTAssertGreaterThan(cached.pixelWidth, 0)
                XCTAssertGreaterThan(cached.pixelHeight, 0)
                XCTAssertGreaterThan(cached.size.width, 0)
                XCTAssertGreaterThan(cached.size.height, 0)
            }
        }
    }
}
