import SwiftUI
import UIKit
import XCTest

@testable import bili

final class HomeFeedNativeCollectionViewTests: XCTestCase {
    @MainActor func testHomeFeedNativeControllerUsesPureUIKitCellsAcrossAllFourLayouts() {
        let suiteName = "HomeFeedNativeCollectionViewTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: suiteName))
        let api = BiliAPIClient(
            session: URLSession(configuration: .ephemeral), sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore.shared)
        let viewModel = HomeViewModel(api: api, libraryStore: libraryStore, sessionStore: sessionStore)
        let videos = (1...8).map { makeVideo(index: $0) }
        viewModel.updateFeed(videos)
        viewModel.updateLastSeenMarkerIndex(4)
        viewModel.state = .loaded

        let scrollActions = HomeFeedScrollActions()
        let style = makeStyleSnapshot()
        let actions = makeContentActions()

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let controller = HomeFeedNativeCollectionViewController(
            props: makeProps(
                viewModel: viewModel, scrollActions: scrollActions, layout: .doubleColumn, style: style,
                actions: actions))
        window.rootViewController = controller
        window.makeKeyAndVisible()

        for layout in HomeFeedLayout.allCases {
            controller.update(
                props: makeProps(
                    viewModel: viewModel, scrollActions: scrollActions, layout: layout, style: style, actions: actions))
            controller.view.frame = window.bounds
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            controller.collectionView.layoutIfNeeded()

            // Verify contentScrollView is registered for TabBar minimization and top scroll edge blur.
            XCTAssertTrue(controller.contentScrollView(for: .top) === controller.collectionView)
            XCTAssertTrue(controller.contentScrollView(for: .bottom) === controller.collectionView)
            XCTAssertEqual(controller.collectionView.contentInset.top, 0, accuracy: 0.5)

            // 8 videos + 1 lastSeenMarker = 9 items
            XCTAssertEqual(controller.collectionView.numberOfItems(inSection: 0), 9, "Layout \(layout) item count")
            let visibleCells = controller.collectionView.visibleCells
            XCTAssertFalse(visibleCells.isEmpty, "Layout \(layout) should render visible pure UIKit cells")
            for cell in visibleCells {
                XCTAssertFalse(
                    containsSwiftUIHostingView(cell),
                    "Home feed cell \(type(of: cell)) in \(layout) must not contain UIHostingController/_UIHostingView")
            }
        }
    }

    @MainActor func testHomeFeedCoverRequestMatchesPrefetchProfileCacheKeyAcrossAllLayoutsAndRatios() throws {
        let video = makeVideo(index: 1)
        let display = VideoCardDisplayModel(video: video)
        let rawSource = try XCTUnwrap(display.sourceCoverURL?.absoluteString)

        for layout in HomeFeedLayout.allCases {
            for ratio in VideoCoverAspectRatio.allCases {
                let metrics = HomeFeedLayoutMetrics(
                    mode: layout, containerWidth: 393, viewportHeight: 852, coverAspectRatio: ratio)
                let profile = HomeFeedCoverPrefetchProfile.make(layout: layout, metrics: metrics, displayScale: 3)
                let prefetchedSource = try XCTUnwrap(profile.source(for: rawSource))
                let cellRequest = HomeFeedNativeCoverRequest.make(display: display, profile: profile)

                XCTAssertEqual(
                    cellRequest.primaryURL, prefetchedSource.url,
                    "Cell cover URL must match prefetch URL 1:1 for \(layout) / \(ratio)")
                XCTAssertEqual(
                    cellRequest.fallbackURL, prefetchedSource.fallbackURL,
                    "Cell fallback URL must match prefetch fallback URL for \(layout) / \(ratio)")
                XCTAssertEqual(cellRequest.targetPixelSize, profile.targetPixelSize)
                XCTAssertEqual(cellRequest.displayScale, profile.resolvedDisplayScale)
                XCTAssertEqual(cellRequest.displayScale, 3)
            }
        }
    }

    @MainActor func testHomeFeedDeterministicLayoutHeightsAdaptToModesAndDynamicType() {
        let standard = makeStyleSnapshot(contentSizeCategory: .large)
        let accessible = makeStyleSnapshot(contentSizeCategory: .accessibilityLarge)

        let doubleStd = HomeFeedNativeLayoutCalculator.doubleColumnCardHeight(
            coverWidth: 174, aspectRatio: 16.0 / 9.0, isBordered: false, style: standard)
        let doubleBordered = HomeFeedNativeLayoutCalculator.doubleColumnCardHeight(
            coverWidth: 174, aspectRatio: 16.0 / 9.0, isBordered: true, style: standard)
        let doubleA11y = HomeFeedNativeLayoutCalculator.doubleColumnCardHeight(
            coverWidth: 174, aspectRatio: 16.0 / 9.0, isBordered: false, style: accessible)

        XCTAssertEqual(doubleBordered - doubleStd, 10, accuracy: 1)
        XCTAssertGreaterThan(doubleA11y, doubleStd)
        // Double-column 2-line title height matches StableVideoTitleText.minimumTwoLineHeight(for: .homeCompact).
        let expectedMinTwoLine = StableVideoTitleText.minimumTwoLineHeight(for: .homeCompact, dynamicTypeSize: .large)
        XCTAssertGreaterThanOrEqual(standard.doubleTitleTwoLineHeight, expectedMinTwoLine)
        // Verify 2-line Chinese title actually wraps to 2 lines (not squashed to 1 line by paragraph lineBreakMode).
        let probeLabel = UILabel()
        probeLabel.numberOfLines = 2
        probeLabel.lineBreakMode = .byTruncatingTail
        probeLabel.attributedText = HomeFeedNativeLayoutCalculator.titleAttributedString(
            "这是一段一定会换到第二行显示的首页双列测试中文视频标题", font: standard.doubleTitleFont)
        let probeHeight = probeLabel.sizeThatFits(CGSize(width: 170, height: CGFloat.greatestFiniteMagnitude)).height
        XCTAssertGreaterThanOrEqual(probeHeight, expectedMinTwoLine - 1)

        let singleShort = HomeFeedNativeLayoutCalculator.singleColumnCardHeight(
            cellID: "short", title: "短标题", cardWidth: 361, aspectRatio: 16.0 / 9.0, isFirstCell: true,
            isMultiColumn: false, style: standard)
        let singleLongTitleHeight = HomeFeedNativeLayoutCalculator.measureSingleColumnTitleHeight(
            cellID: "long-check",
            title: "这是一段超过两行显示上限的非常非常长的测试视频标题用来验证单列卡片标题高度自适应计算是否正确",
            width: 361, style: standard)
        XCTAssertGreaterThanOrEqual(singleLongTitleHeight, 40)
        let singleLong = HomeFeedNativeLayoutCalculator.singleColumnCardHeight(
            cellID: "long",
            title: "这是一段超过两行显示上限的非常非常长的测试视频标题用来验证单列卡片标题高度自适应计算是否正确",
            cardWidth: 361, aspectRatio: 16.0 / 9.0, isFirstCell: false, isMultiColumn: false, style: standard)
        XCTAssertGreaterThan(singleLong, singleShort)

        let compactStd = HomeFeedNativeLayoutCalculator.borderedSingleColumnCardHeight(
            coverSize: VideoCoverAspectRatio.sixteenByNine.compactRowCoverSize, style: standard)
        let compactA11y = HomeFeedNativeLayoutCalculator.borderedSingleColumnCardHeight(
            coverSize: VideoCoverAspectRatio.sixteenByNine.compactRowCoverSize, style: accessible)
        XCTAssertGreaterThanOrEqual(compactStd, 108)
        XCTAssertGreaterThan(compactA11y, compactStd)
    }

    @MainActor func testHomeFeedCellStoreFastAppendReusesPrefixAndHandlesReplacement() {
        var store = HomeFeedCellStore()
        let batch1 = (1...10).map { makeVideo(index: $0) }
        let cells1 = store.update(with: batch1)
        XCTAssertEqual(cells1.count, 10)
        XCTAssertEqual(cells1.map(\.index), Array(0..<10))

        // Same input is O(1) reuse
        let cells1Again = store.update(with: batch1)
        XCTAssertEqual(cells1Again, cells1)

        // Pure append reuses prefix and appends delta
        let batch2 = batch1 + (11...15).map { makeVideo(index: $0) }
        let cells2 = store.update(with: batch2)
        XCTAssertEqual(cells2.count, 15)
        XCTAssertEqual(Array(cells2.prefix(10)), cells1)
        XCTAssertEqual(cells2.last?.index, 14)

        // Full replacement resets cleanly
        let fresh = (100...104).map { makeVideo(index: $0) }
        let cellsFresh = store.update(with: fresh)
        XCTAssertEqual(cellsFresh.count, 5)
        XCTAssertEqual(cellsFresh.first?.id, "BV1home100")
    }

    @MainActor func testHomeFeedNativeContextMenuAndAccessibilityActionsParity() {
        let video = makeVideo(index: 1)
        let cardMenuActions = HomeVideoCardMenuActions(
            canAddWatchLater: true,
            addToWatchLater: { _ in },
            openOwnerSpace: { _ in },
            onCopyText: { _, _ in })
        let feedbackActions = HomeRecommendationFeedbackActions(
            canSubmit: true,
            canSynchronizeBlock: true,
            isBusy: false,
            submit: { _, _, _ in },
            block: { _, _ in })

        let menu = HomeFeedNativeContextMenuBuilder.makeMenu(
            for: video, cardMenuActions: cardMenuActions, recommendationFeedback: feedbackActions)
        XCTAssertNotNil(menu)
        XCTAssertGreaterThanOrEqual(menu?.children.count ?? 0, 3)

        let a11yActions = HomeFeedNativeContextMenuBuilder.makeAccessibilityActions(
            for: video, cardMenuActions: cardMenuActions, recommendationFeedback: feedbackActions)
        let names = Set(a11yActions.map(\.name))
        XCTAssertTrue(names.contains("添加到稍后再看"))
        XCTAssertTrue(names.contains("查看 UP 主空间"))
        XCTAssertTrue(names.contains("复制视频链接"))
        XCTAssertTrue(names.contains("复制 BV 号"))
        XCTAssertTrue(names.contains("分享视频"))
        XCTAssertTrue(names.contains("仅在本机屏蔽该 UP"))
    }

    // MARK: - Helpers

    private func makeVideo(index: Int) -> VideoItem {
        VideoItem(
            bvid: "BV1home\(index)",
            aid: index * 100,
            title: "首页纯 UIKit 测试视频标题 #\(index)",
            pic: "https://i0.hdslb.com/bfs/archive/home_\(index).jpg",
            desc: nil,
            duration: 185 + index,
            pubdate: 1_735_000_000,
            owner: VideoOwner(mid: 10_000 + index, name: "测试UP\(index)", face: nil),
            stat: VideoStat(view: 12_345 + index, danmaku: 88, reply: 12, like: 99, coin: 56, favorite: 34),
            cid: index * 1000,
            pages: nil,
            dimension: VideoDimension(width: 1920, height: 1080, rotate: 0)
        )
    }

    @MainActor private func makeStyleSnapshot(
        contentSizeCategory: UIContentSizeCategory = .large
    ) -> HomeFeedNativeStyleSnapshot {
        HomeFeedNativeStyleSnapshot(
            contentSizeCategory: contentSizeCategory,
            displayScale: 3,
            reduceMotion: false,
            reduceTransparency: false,
            increasedContrast: false,
            showsVideoCoverStats: true,
            showsVideoCoverDurationBadges: true,
            appTintColor: .systemPink,
            appTintFillColor: .systemPink,
            softBadgeTextColor: .systemPink
        )
    }

    @MainActor private func makeContentActions() -> HomeFeedContentActions {
        HomeFeedContentActions(
            onVideoSelect: nil,
            onVideoTap: { _ in },
            onVideoPress: { _ in },
            onCardAppear: { _, _ in },
            onCardDisappear: { _ in },
            onLoadMore: { _ in },
            onRetryLoadMore: {},
            onRefreshFromLastSeenMarker: {})
    }

    @MainActor private func makeProps(
        viewModel: HomeViewModel,
        scrollActions: HomeFeedScrollActions,
        layout: HomeFeedLayout,
        style: HomeFeedNativeStyleSnapshot,
        actions: HomeFeedContentActions
    ) -> HomeFeedNativeCollectionViewController.Props {
        HomeFeedNativeCollectionViewController.Props(
            viewModel: viewModel,
            scrollActions: scrollActions,
            layout: layout,
            coverAspectRatio: .sixteenByNine,
            padGridColumnDensity: .defaultValue,
            horizontalSizeClass: .compact,
            prefersSoftTopScrollEdgeEffect: false,
            bottomScrollEdgeBlurEnabled: false,
            usesBottomFloatingTabBar: true,
            rootTabScrollRequest: nil,
            chromeTitleState: nil,
            style: style,
            actions: actions,
            topScrollRequestID: scrollActions.topScrollRequestID,
            topScrollRequestIsAnimated: scrollActions.topScrollRequestIsAnimated,
            programmaticRefreshRequestID: scrollActions.programmaticRefreshRequestID
        )
    }

    private func containsSwiftUIHostingView(_ view: UIView) -> Bool {
        let name = NSStringFromClass(type(of: view))
        if name.contains("HostingView") || name.contains("UIHosting") { return true }
        for subview in view.subviews {
            if containsSwiftUIHostingView(subview) { return true }
        }
        return false
    }
}
