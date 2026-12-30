import XCTest

@testable import bili

@MainActor final class VideoDetailOwnerMenuTests: XCTestCase {
    func testRetiredExperimentPreferenceIsRemovedForEitherValue() {
        for enabled in [false, true] {
            let suite = "owner-menu-tests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let key = "cc.bili.experimental.videoDetailOwnerMenu.v1"
            defaults.set(enabled, forKey: key)
            _ = LibraryStore(userDefaults: defaults)
            XCTAssertNil(defaults.object(forKey: key))
        }
    }
    func testActionStripUsesCompactLeftAlignedGeometryWithoutOverflow() {
        let widths: [CGFloat] = [160, 220, 226, 240, 320, 390, 768]
        for width in widths {
            let layout = VideoDetailActionStripLayout(contentWidth: width)
            XCTAssertEqual(layout.avatarColumnWidth, layout.columnWidth)
            XCTAssertLessThanOrEqual(layout.contentGroupWidth, width + 0.001)
            XCTAssertGreaterThan(layout.columnWidth, 0)
            XCTAssertEqual(layout.avatarActionSpacing, layout.actionSpacing, accuracy: 0.001)
            if width >= 220 { XCTAssertEqual(layout.contentGroupWidth, width, accuracy: 0.001) }
        }
        let wideLayout = VideoDetailActionStripLayout(contentWidth: 390)
        XCTAssertEqual(wideLayout.avatarActionSpacing, 42.5, accuracy: 0.001)
        XCTAssertEqual(wideLayout.actionSpacing, 42.5, accuracy: 0.001)
        XCTAssertEqual(wideLayout.contentGroupWidth, wideLayout.contentWidth, accuracy: 0.001)
    }
    func testVideoDetailInfoPresentationSplitsOwnerNameAndFormatsDotMetadata() {
        let store = VideoDetailDescriptionRenderStore()
        var snapshot = VideoDetailDescriptionRenderSnapshot()
        snapshot.titleText = "8K 电影机实测"
        snapshot.owner = VideoOwner(mid: 1, name: "  影视飓风 ", face: nil)
        snapshot.viewCountText = "128.4万"
        snapshot.publishDateText = "11-28"
        snapshot.descriptionText = "第一行简介\n第二行简介"
        store.update(snapshot)
        let collapsed = VideoDetailInfoPresentation(store: store, isExpanded: false)
        XCTAssertTrue(collapsed.hasDescriptionContent)
        XCTAssertEqual(collapsed.ownerName, "影视飓风")
        XCTAssertEqual(collapsed.detailMetadataText, "128.4万观看 · 11-28")
        XCTAssertEqual(collapsed.metadataText, "影视飓风 · 128.4万观看 · 11-28")
        let expanded = VideoDetailInfoPresentation(store: store, isExpanded: true)
        XCTAssertTrue(expanded.hasDescriptionContent)
        XCTAssertEqual(expanded.ownerName, "影视飓风")
        XCTAssertEqual(expanded.detailMetadataText, "128.4万观看 · 11-28")
        XCTAssertEqual(expanded.metadataText, "影视飓风 · 128.4万观看 · 11-28")
    }
    @MainActor func testCollapsedInfoTitleUsesTwoLinesAndExpandButtonPolicy() {
        XCTAssertEqual(VideoDetailInfoTitleText.resolvedLineLimit(isExpanded: false), 2)
        XCTAssertNil(VideoDetailInfoTitleText.resolvedLineLimit(isExpanded: true))
        let store = VideoDetailDescriptionRenderStore()
        var withDescription = VideoDetailDescriptionRenderSnapshot()
        withDescription.titleText = "短标题"
        withDescription.descriptionText = "这里是视频简介"
        store.update(withDescription)
        let presentationWithDescription = VideoDetailInfoPresentation(store: store, isExpanded: false)
        XCTAssertTrue(
            VideoDetailResolvedInfoContent.canToggleExpansion(
                allowsCollapse: true, presentation: presentationWithDescription))
        XCTAssertFalse(
            VideoDetailResolvedInfoContent.canToggleExpansion(
                allowsCollapse: false, presentation: presentationWithDescription))
        var singleLineTitleNoDescription = VideoDetailDescriptionRenderSnapshot()
        singleLineTitleNoDescription.titleText = "这是一个单行就能完整放下的标题"
        singleLineTitleNoDescription.descriptionText = "这个视频暂时没有简介。"
        store.update(singleLineTitleNoDescription)
        let presentationSingleLine = VideoDetailInfoPresentation(store: store, isExpanded: false)
        XCTAssertFalse(presentationSingleLine.hasDescriptionContent)
        XCTAssertFalse(
            VideoDetailResolvedInfoContent.canToggleExpansion(
                allowsCollapse: true, presentation: presentationSingleLine, contentWidth: 358))
        var truncatedTitleNoDescription = VideoDetailDescriptionRenderSnapshot()
        truncatedTitleNoDescription.titleText =
            "这是一个超过两行折叠限制的超长视频标题测试文本，用于在没有视频简介时验证只有发生实际截断才会展示展开按钮"
        truncatedTitleNoDescription.descriptionText = "这个视频暂时没有简介。"
        store.update(truncatedTitleNoDescription)
        let presentationTruncated = VideoDetailInfoPresentation(store: store, isExpanded: false)
        XCTAssertFalse(presentationTruncated.hasDescriptionContent)
        XCTAssertTrue(
            VideoDetailResolvedInfoContent.canToggleExpansion(
                allowsCollapse: true, presentation: presentationTruncated, contentWidth: 358))
        var shortTitleNoDescription = VideoDetailDescriptionRenderSnapshot()
        shortTitleNoDescription.titleText = "简短标题"
        shortTitleNoDescription.descriptionText = ""
        store.update(shortTitleNoDescription)
        let presentationShort = VideoDetailInfoPresentation(store: store, isExpanded: false)
        XCTAssertFalse(
            VideoDetailResolvedInfoContent.canToggleExpansion(
                allowsCollapse: true, presentation: presentationShort, contentWidth: 358))
    }
    @MainActor func testRelatedArtworkPrefetchSpecMatchesRelatedRowDimensionsAndRuntimeSettingsMirrorLibrary() {
        let spec = VideoDetailViewModel.relatedArtworkPrefetchSpec(
            layoutWidth: 390, displayScale: 3, prefersConservativePlayback: false)
        XCTAssertEqual(spec.maximumPixelLength, VideoDetailRelatedStyle.standardCoverMaximumPixelLength)
        let expectedSize = VideoDetailRelatedListLayout(layoutWidth: 390).coverSize
        XCTAssertEqual(spec.coverSize, expectedSize)
        XCTAssertEqual(
            spec.targetPixelSize,
            String.biliThumbnailMaxPixelSide(
                fitting: expectedSize, scale: 3,
                maximumPixelLength: VideoDetailRelatedStyle.standardCoverMaximumPixelLength))
        let library = LibraryStore(userDefaults: UserDefaults(suiteName: #function)!)
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(library)
        XCTAssertEqual(runtime.usesCustomPlaybackControlsOverlay, library.usesCustomPlaybackControlsOverlay)
        XCTAssertEqual(runtime.commentBodyCollapseLineLimit, library.commentBodyCollapseLineLimit)
        XCTAssertEqual(runtime.commentInlineReplyExpandThreshold, library.commentInlineReplyExpandThreshold)
    }
    @MainActor func testVideoPlayerUIPolishLayoutAndAccessibilityInvariants() {
        XCTAssertGreaterThanOrEqual(VideoDetailNativeCompactEntryLayoutCalculator.stepButtonTouchSide, 44)
        XCTAssertEqual(VideoDetailRelatedStyle.rowVerticalPadding, 6)
        XCTAssertEqual(VideoDetailRelatedStyle.coverCornerRadius, 10)
        XCTAssertGreaterThanOrEqual(PlayerControlEdgeScrimPolicy.bottomMaxOpacity, 0.55)
        XCTAssertEqual(PlayerNativeControlMetrics.portrait.controlHeight, 36)
        XCTAssertGreaterThanOrEqual(PlayerNativeControlMetrics.portrait.controlSpacing, 10)

        let compactActions = VideoDetailCompactFourActionStripLayout(contentWidth: 353)
        XCTAssertEqual(compactActions.contentGroupWidth, 353, accuracy: 0.001)
        XCTAssertGreaterThan(compactActions.actionSpacing, 20)

        let placeholderModel = VideoDetailActionStripModel(
            owner: VideoOwner(mid: 7, name: "测试UP", face: nil), ownerFanCountText: "粉丝 -",
            canFavorite: true, shareURL: nil, shareSubject: "", shareMessage: "", contentWidth: 353,
            isFollowing: false, isLiked: false, isCoined: false, isFavorited: false, coinCount: 0,
            isMutatingLike: false, isMutatingCoin: false, isMutatingFavorite: false, isMutatingFollow: false)
        XCTAssertNil(placeholderModel.displayOwnerFanSubtitle)
        XCTAssertTrue(placeholderModel.reservesOwnerFanSubtitleSpace)

        let populatedModel = VideoDetailActionStripModel(
            owner: VideoOwner(mid: 7, name: "测试UP", face: nil), ownerFanCountText: "128万粉丝",
            canFavorite: true, shareURL: nil, shareSubject: "", shareMessage: "", contentWidth: 353,
            isFollowing: false, isLiked: false, isCoined: false, isFavorited: false, coinCount: 0,
            isMutatingLike: false, isMutatingCoin: false, isMutatingFavorite: false, isMutatingFollow: false)
        XCTAssertEqual(populatedModel.displayOwnerFanSubtitle, "128万粉丝")
        XCTAssertTrue(populatedModel.reservesOwnerFanSubtitleSpace)

        let ownerlessModel = VideoDetailActionStripModel(
            owner: nil, ownerFanCountText: "粉丝 -",
            canFavorite: true, shareURL: nil, shareSubject: "", shareMessage: "", contentWidth: 353,
            isFollowing: false, isLiked: false, isCoined: false, isFavorited: false, coinCount: 0,
            isMutatingLike: false, isMutatingCoin: false, isMutatingFavorite: false, isMutatingFollow: false)
        XCTAssertFalse(ownerlessModel.reservesOwnerFanSubtitleSpace)
    }
}
