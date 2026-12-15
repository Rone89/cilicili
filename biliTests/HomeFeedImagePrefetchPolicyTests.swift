import XCTest

@testable import bili

final class HomeFeedImagePrefetchPolicyTests: XCTestCase {
    @MainActor func testInitialPrefetchAdaptsToLayoutAndEnvironment() {
        XCTAssertEqual(
            HomeFeedImagePrefetchPolicy.initialPrefetchLimit(layout: .singleColumn, isConservative: false), 8)
        XCTAssertEqual(
            HomeFeedImagePrefetchPolicy.initialPrefetchLimit(layout: .doubleColumn, isConservative: false), 12)
        XCTAssertEqual(
            HomeFeedImagePrefetchPolicy.initialPrefetchLimit(layout: .doubleColumn, isConservative: true), 4)
        XCTAssertEqual(HomeFeedImagePrefetchPolicy.maximumConcurrentLoads(isConservative: false), 6)
        XCTAssertEqual(HomeFeedImagePrefetchPolicy.maximumConcurrentLoads(isConservative: true), 2)
        XCTAssertEqual(HomeFeedImagePrefetchPolicy.lookaheadDebounceNanoseconds(), 30_000_000)
    }
    @MainActor func testLookaheadStartsBeyondVisibleViewport() {
        XCTAssertEqual(HomeFeedImagePrefetchPolicy.lookaheadStartIndex(visibleIndex: 3, layout: .singleColumn), 6)
        XCTAssertEqual(HomeFeedImagePrefetchPolicy.lookaheadStartIndex(visibleIndex: 3, layout: .doubleColumn), 7)
    }
    @MainActor func testBorderedSingleColumnProfileMatchesRenderedCoverDimensions() throws {
        let profile16x9 = HomeFeedCoverPrefetchProfile.make(
            layout: .borderedSingleColumn,
            metrics: HomeFeedLayoutMetrics(mode: .borderedSingleColumn, containerWidth: 390, coverAspectRatio: .sixteenByNine),
            displayScale: 3)
        let source16x9 = try XCTUnwrap(profile16x9.source(for: "https://i0.hdslb.com/bfs/archive/example.jpg"))
        XCTAssertEqual(profile16x9.targetPixelSize, 432)
        XCTAssertTrue(source16x9.url.absoluteString.contains("@432w_240h"))

        let profile16x10 = HomeFeedCoverPrefetchProfile.make(
            layout: .borderedSingleColumn,
            metrics: HomeFeedLayoutMetrics(mode: .borderedSingleColumn, containerWidth: 390, coverAspectRatio: .sixteenByTen),
            displayScale: 3)
        let source16x10 = try XCTUnwrap(profile16x10.source(for: "https://i0.hdslb.com/bfs/archive/example.jpg"))
        XCTAssertEqual(profile16x10.targetPixelSize, 432)
        XCTAssertTrue(source16x10.url.absoluteString.contains("@432w_272h"))

        let profile4x3 = HomeFeedCoverPrefetchProfile.make(
            layout: .borderedSingleColumn,
            metrics: HomeFeedLayoutMetrics(mode: .borderedSingleColumn, containerWidth: 390, coverAspectRatio: .fourByThree),
            displayScale: 3)
        let source4x3 = try XCTUnwrap(profile4x3.source(for: "https://i0.hdslb.com/bfs/archive/example.jpg"))
        XCTAssertEqual(profile4x3.targetPixelSize, 432)
        XCTAssertTrue(source4x3.url.absoluteString.contains("@432w_320h"))
    }
    @MainActor func testVideoCoverAspectRatioPreferencePersistsAndDrivesLayoutsAndPlaceholders() throws {
        let defaultsName = "VideoCoverAspectRatioTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }

        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(store.videoCoverAspectRatio, .sixteenByNine)
        XCTAssertTrue(SettingsBackupKeyFilter.isEligibleKey(VideoCoverAspectRatio.storageKey))

        store.setVideoCoverAspectRatio(.sixteenByTen)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).videoCoverAspectRatio, .sixteenByTen)
        XCTAssertEqual(RootRuntimeSettingsSnapshot(libraryStore: store).videoCoverAspectRatio, .sixteenByTen)

        store.setVideoCoverAspectRatio(.fourByThree)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).videoCoverAspectRatio, .fourByThree)

        defaults.set("invalid", forKey: VideoCoverAspectRatio.storageKey)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).videoCoverAspectRatio, .sixteenByNine)

        XCTAssertTrue(
            MineSearchCatalog.search("视频封面比例").contains(where: { $0.route == .homeAndSearchSettings }))
        XCTAssertTrue(
            MineSearchCatalog.search("4:3").contains(where: { $0.route == .homeAndSearchSettings }))

        // Compact row / library / dynamic compact placeholder & card sizes follow aspect ratio.
        XCTAssertEqual(VideoCoverAspectRatio.sixteenByNine.compactRowCoverSize, CGSize(width: 140, height: 79))
        XCTAssertEqual(VideoCoverAspectRatio.sixteenByTen.compactRowCoverSize, CGSize(width: 140, height: 88))
        XCTAssertEqual(VideoCoverAspectRatio.fourByThree.compactRowCoverSize, CGSize(width: 140, height: 105))
        XCTAssertEqual(VideoCoverAspectRatio.sixteenByNine.libraryRowCoverSize, CGSize(width: 92, height: 52))
        XCTAssertEqual(VideoCoverAspectRatio.sixteenByTen.libraryRowCoverSize, CGSize(width: 92, height: 58))
        XCTAssertEqual(VideoCoverAspectRatio.fourByThree.libraryRowCoverSize, CGSize(width: 92, height: 69))
        XCTAssertEqual(VideoCoverAspectRatio.sixteenByNine.dynamicCompactCoverSize, CGSize(width: 118, height: 66))
        XCTAssertEqual(VideoCoverAspectRatio.sixteenByTen.dynamicCompactCoverSize, CGSize(width: 118, height: 74))
        XCTAssertEqual(VideoCoverAspectRatio.fourByThree.dynamicCompactCoverSize, CGSize(width: 118, height: 89))

        // Home feed metrics (card + skeleton) update deterministically across ratios.
        let m16x9 = HomeFeedLayoutMetrics(mode: .doubleColumn, containerWidth: 390, coverAspectRatio: .sixteenByNine)
        let m16x10 = HomeFeedLayoutMetrics(mode: .doubleColumn, containerWidth: 390, coverAspectRatio: .sixteenByTen)
        let m4x3 = HomeFeedLayoutMetrics(mode: .doubleColumn, containerWidth: 390, coverAspectRatio: .fourByThree)
        XCTAssertNotEqual(m16x9, m16x10)
        XCTAssertLessThan(m16x9.doubleColumnFixedCoverSize!.height, m16x10.doubleColumnFixedCoverSize!.height)
        XCTAssertLessThan(m16x10.doubleColumnFixedCoverSize!.height, m4x3.doubleColumnFixedCoverSize!.height)

        // Related video layout (shared by VideoDetailRelatedRow & VideoDetailRelatedPlaceholderList).
        let rel16x9 = VideoDetailRelatedListLayout(layoutWidth: 390, coverAspectRatio: .sixteenByNine)
        let rel16x10 = VideoDetailRelatedListLayout(layoutWidth: 390, coverAspectRatio: .sixteenByTen)
        let rel4x3 = VideoDetailRelatedListLayout(layoutWidth: 390, coverAspectRatio: .fourByThree)
        XCTAssertEqual(rel16x9.coverSize.width, rel4x3.coverSize.width)
        XCTAssertLessThan(rel16x9.coverSize.height, rel16x10.coverSize.height)
        XCTAssertLessThan(rel16x10.coverSize.height, rel4x3.coverSize.height)

        // Dynamic uniform grid & waterfall thumbnail sizing match 16:10 and 4:3 cleanly.
        XCTAssertEqual(DynamicGridCardMetrics.mediaHeight(forCardWidth: 240, videoAspectRatio: VideoCoverAspectRatio.sixteenByTen.ratio), 150)
        XCTAssertEqual(DynamicGridCardMetrics.mediaHeight(forCardWidth: 240, videoAspectRatio: VideoCoverAspectRatio.fourByThree.ratio), 180)
        let cover4x3 = try XCTUnwrap(
            DynamicWaterfallCoverThumbnailSizing.resolveCoverRequest(
                rawURLString: "https://i0.hdslb.com/bfs/archive/ratio-test.jpg", isDrawPhoto: false,
                cardWidth: 180, mediaHeight: 135, aspectRatio: VideoCoverAspectRatio.fourByThree.ratio))
        XCTAssertEqual(
            cover4x3.url.absoluteString,
            "https://i0.hdslb.com/bfs/archive/ratio-test.jpg".biliCoverThumbnailURL(width: 480, height: 360))
    }
}
