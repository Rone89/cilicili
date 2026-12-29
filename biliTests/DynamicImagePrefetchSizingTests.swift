import XCTest

@testable import bili

final class DynamicImagePrefetchSizingTests: XCTestCase {
    @MainActor func testSingleImagePrefetchMatchesExpandedThumbnailRequest() {
        // This test checks the requested size; automatic quality also depends on device state.
        let defaults = UserDefaults.standard
        let key = RemoteImageClarityPreset.storageKey
        let previous = defaults.object(forKey: key)
        defer { if let previous { defaults.set(previous, forKey: key) } else { defaults.removeObject(forKey: key) } }
        defaults.set(RemoteImageClarityPreset.high.rawValue, forKey: key)
        let request = DynamicImageThumbnailSizing.prefetchRequest(for: image(), imageCount: 1, usesCompactImages: false)
        XCTAssertEqual(request?.targetPixelSize, 1280)
        XCTAssertTrue(request?.source.url.absoluteString.contains("@1280w") == true)
    }
    @MainActor func testGridImagePrefetchMatchesCompactThumbnailRequest() {
        let request = DynamicImageThumbnailSizing.prefetchRequest(for: image(), imageCount: 4, usesCompactImages: false)
        XCTAssertEqual(request?.targetPixelSize, 420)
        XCTAssertTrue(request?.source.url.absoluteString.contains("@420w") == true)
    }
    @MainActor func testConservativeImagePrefetchUsesReducedTargets() {
        XCTAssertEqual(
            DynamicImageThumbnailSizing.targetPixelSize(usesExpandedImage: true, usesCompactImages: true), 960)
        XCTAssertEqual(
            DynamicImageThumbnailSizing.targetPixelSize(usesExpandedImage: false, usesCompactImages: true), 360)
    }
    private func image() -> DynamicImageItem {
        DynamicImageItem(url: "https://i0.hdslb.com/bfs/archive/example.jpg", width: 1600, height: 900, size: nil)
    }
    @MainActor func testDynamicImageDecodesGIFMetadataAndViewerURL() throws {
        let data = """
            {
                "url": "https://i0.hdslb.com/bfs/dynamic/preview.jpg",
                "width": 640,
                "height": 360,
                "is_gif": true,
                "gif_url": "https://i0.hdslb.com/bfs/dynamic/animation.gif"
            }
            """.data(using: .utf8)!
        let image = try JSONDecoder().decode(DynamicImageItem.self, from: data)
        XCTAssertTrue(image.isAnimatedGIF)
        XCTAssertEqual(image.mediaBadgeText, "GIF")
        XCTAssertEqual(image.normalizedAnimatedImageURL, "https://i0.hdslb.com/bfs/dynamic/animation.gif")
    }
    @MainActor func testDynamicImageDecodesLivePhotoObject() throws {
        let data = """
            {
                "url": "https://i0.hdslb.com/bfs/dynamic/live.jpg",
                "width": 1080,
                "height": 1920,
                "live_photo": {
                    "video_url": "//upos-sz-mirrorali.bilivideo.com/live.mov"
                }
            }
            """.data(using: .utf8)!
        let image = try JSONDecoder().decode(DynamicImageItem.self, from: data)
        XCTAssertTrue(image.isLiveImage)
        XCTAssertEqual(image.mediaBadgeText, "LIVE")
        XCTAssertEqual(image.normalizedLiveVideoURL, "https://upos-sz-mirrorali.bilivideo.com/live.mov")
        XCTAssertTrue(image.isLongImage)
    }
}

final class ZoomyAnimatedImageDecodeBudgetTests: XCTestCase {
    @MainActor func testNormalBudgetCapsLargeViewerGIFs() {
        let budget = ZoomyAnimatedImageDecodeBudget.make(targetPixelSize: 2_400, isConstrained: false)
        XCTAssertEqual(budget.maximumFrameCount, 24)
        XCTAssertEqual(budget.maximumPixelSize, 1_280)
        XCTAssertEqual(budget.maximumDecodedPixels, 18_000_000)
    }
    @MainActor func testConstrainedBudgetReducesGIFMemoryPressure() {
        let budget = ZoomyAnimatedImageDecodeBudget.make(targetPixelSize: 2_400, isConstrained: true)
        XCTAssertEqual(budget.maximumFrameCount, 14)
        XCTAssertEqual(budget.maximumPixelSize, 900)
        XCTAssertEqual(budget.maximumDecodedPixels, 9_000_000)
    }
    @MainActor func testGIFSamplingSpansTheOriginalTimeline() {
        let budget = ZoomyAnimatedImageDecodeBudget.make(targetPixelSize: 2_400, isConstrained: false)
        let frameIndices = budget.sampledFrameIndices(frameCount: 65, maximumFrameCount: 8)
        XCTAssertEqual(frameIndices.count, 8)
        XCTAssertEqual(frameIndices.first, 0)
        XCTAssertEqual(frameIndices.last, 64)
        XCTAssertEqual(frameIndices, frameIndices.sorted())
        XCTAssertEqual(Set(frameIndices).count, frameIndices.count)
    }
}

final class RemoteImageDisplayCachePolicyTests: XCTestCase {
    @MainActor func testTransientImagesDoNotRetainAnAdditionalDisplayCacheCopy() {
        XCTAssertFalse(RemoteImageDisplayCachePolicy.transient.retainsImage)
    }
    @MainActor func testRetainedImagesKeepTheExistingDisplayCacheBehavior() {
        XCTAssertTrue(RemoteImageDisplayCachePolicy.retained.retainsImage)
    }
}

final class ZoomyThumbnailContentsRectPolicyTests: XCTestCase {
    func testTopAlignmentCropsLongImageFromTop() {
        let rect = ZoomyThumbnailContentsRectPolicy.contentsRect(
            imageSize: CGSize(width: 1000, height: 3000),
            boundsSize: CGSize(width: 200, height: 300),
            contentMode: .scaleAspectFill,
            contentAlignment: .top)
        XCTAssertEqual(rect.origin.x, 0, accuracy: 0.0001)
        XCTAssertEqual(rect.origin.y, 0, accuracy: 0.0001)
        XCTAssertEqual(rect.size.width, 1, accuracy: 0.0001)
        XCTAssertEqual(rect.size.height, 0.5, accuracy: 0.0001)
    }

    func testTopAlignmentKeepsFullRectForWideImage() {
        let rect = ZoomyThumbnailContentsRectPolicy.contentsRect(
            imageSize: CGSize(width: 1600, height: 900),
            boundsSize: CGSize(width: 200, height: 300),
            contentMode: .scaleAspectFill,
            contentAlignment: .top)
        XCTAssertEqual(rect, ZoomyThumbnailContentsRectPolicy.fullContentsRect)
    }

    func testTopAlignmentHandlesSquareImageInSquareAndWideBounds() {
        let squareBoundsRect = ZoomyThumbnailContentsRectPolicy.contentsRect(
            imageSize: CGSize(width: 1000, height: 1000),
            boundsSize: CGSize(width: 200, height: 200),
            contentMode: .scaleAspectFill,
            contentAlignment: .top)
        XCTAssertEqual(squareBoundsRect, ZoomyThumbnailContentsRectPolicy.fullContentsRect)

        let wideBoundsRect = ZoomyThumbnailContentsRectPolicy.contentsRect(
            imageSize: CGSize(width: 1000, height: 1000),
            boundsSize: CGSize(width: 300, height: 150),
            contentMode: .scaleAspectFill,
            contentAlignment: .top)
        XCTAssertEqual(wideBoundsRect.origin.x, 0, accuracy: 0.0001)
        XCTAssertEqual(wideBoundsRect.origin.y, 0, accuracy: 0.0001)
        XCTAssertEqual(wideBoundsRect.size.width, 1, accuracy: 0.0001)
        XCTAssertEqual(wideBoundsRect.size.height, 0.5, accuracy: 0.0001)
    }

    func testCenterAlignmentAndAspectFitRestoreFullContentsRect() {
        let centerRect = ZoomyThumbnailContentsRectPolicy.contentsRect(
            imageSize: CGSize(width: 1000, height: 3000),
            boundsSize: CGSize(width: 200, height: 300),
            contentMode: .scaleAspectFill,
            contentAlignment: .center)
        XCTAssertEqual(centerRect, ZoomyThumbnailContentsRectPolicy.fullContentsRect)

        let fitRect = ZoomyThumbnailContentsRectPolicy.contentsRect(
            imageSize: CGSize(width: 1000, height: 3000),
            boundsSize: CGSize(width: 200, height: 300),
            contentMode: .scaleAspectFit,
            contentAlignment: .top)
        XCTAssertEqual(fitRect, ZoomyThumbnailContentsRectPolicy.fullContentsRect)
    }

    func testZeroAndNonFiniteSizesReturnFullContentsRect() {
        let invalidCases: [(CGSize, CGSize)] = [
            (.zero, CGSize(width: 200, height: 300)),
            (CGSize(width: 1000, height: 3000), .zero),
            (CGSize(width: 0, height: 3000), CGSize(width: 200, height: 300)),
            (CGSize(width: 1000, height: 0), CGSize(width: 200, height: 300)),
            (CGSize(width: -100, height: 300), CGSize(width: 200, height: 300)),
            (CGSize(width: CGFloat.nan, height: 300), CGSize(width: 200, height: 300)),
            (CGSize(width: 1000, height: CGFloat.infinity), CGSize(width: 200, height: 300)),
        ]
        for (imageSize, boundsSize) in invalidCases {
            XCTAssertEqual(
                ZoomyThumbnailContentsRectPolicy.contentsRect(
                    imageSize: imageSize,
                    boundsSize: boundsSize,
                    contentMode: .scaleAspectFill,
                    contentAlignment: .top),
                ZoomyThumbnailContentsRectPolicy.fullContentsRect)
        }
    }
}

final class DynamicFeedCardPrebuiltImageModelTests: XCTestCase {
    @MainActor func testDisplayModelPrebuildsImageDisplayAndPreviewItemsConsistently() throws {
        let json = """
            {
              "id_str": "9001001",
              "type": "DYNAMIC_TYPE_DRAW",
              "modules": {
                "module_dynamic": {
                  "major": {
                    "draw": {
                      "items": [
                        {"src": "https://i0.hdslb.com/bfs/dynamic/a.jpg", "width": 800, "height": 2400},
                        {"src": "https://i0.hdslb.com/bfs/dynamic/a.jpg", "width": 800, "height": 800},
                        {"src": "https://i0.hdslb.com/bfs/dynamic/b.jpg", "width": 1600, "height": 900}
                      ]
                    }
                  }
                }
              }
            }
            """
        let item = try JSONDecoder.bili.decode(DynamicFeedItem.self, from: Data(json.utf8))
        let display = DynamicFeedCardDisplayModel(item: item)
        let expectedDisplayItems = DynamicImageDisplayItems.make(from: display.imageItems)
        let expectedPreviewItems = DynamicImageDisplayItems.previewItems(from: expectedDisplayItems)

        XCTAssertEqual(display.imageDisplayItems.count, expectedDisplayItems.count)
        XCTAssertEqual(display.imageDisplayItems.map(\.id), expectedDisplayItems.map(\.id))
        XCTAssertEqual(display.imageDisplayItems.map(\.index), expectedDisplayItems.map(\.index))
        XCTAssertEqual(display.imageDisplayItems.map(\.aspectRatio), expectedDisplayItems.map(\.aspectRatio))
        XCTAssertEqual(display.imageDisplayItems.map(\.isLongImage), expectedDisplayItems.map(\.isLongImage))
        XCTAssertEqual(display.imagePreviewItems, expectedPreviewItems)
    }
}
