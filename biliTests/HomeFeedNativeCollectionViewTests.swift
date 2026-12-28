import os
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

    @MainActor func testHomeFeedNativeFlowLayoutMatchesMetricsInsetsAndSpacing() {
        let suiteName = "HomeFeedNativeSpacingParityTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: suiteName))
        let api = BiliAPIClient(
            session: URLSession(configuration: .ephemeral), sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore.shared)
        let viewModel = HomeViewModel(api: api, libraryStore: libraryStore, sessionStore: sessionStore)
        viewModel.updateFeed((1...6).map { makeVideo(index: $0) })
        viewModel.state = .loaded

        let scrollActions = HomeFeedScrollActions()
        let style = makeStyleSnapshot()
        let actions = makeContentActions()
        let cases: [(CGSize, UserInterfaceSizeClass, HomeFeedLayout, CGFloat, CGFloat, CGFloat)] = [
            (CGSize(width: 393, height: 852), .compact, .doubleColumn, 12, 10, 18),
            (CGSize(width: 393, height: 852), .compact, .borderedDoubleColumn, 12, 10, 14),
            (CGSize(width: 393, height: 852), .compact, .singleColumn, 16, 18, 0),
            (CGSize(width: 440, height: 956), .compact, .doubleColumn, 12, 10, 18),
            (CGSize(width: 466, height: 678), .compact, .doubleColumn, 12, 10, 18),
            (CGSize(width: 951, height: 669), .regular, .doubleColumn, 28, 14, 20),
            (CGSize(width: 951, height: 669), .regular, .borderedDoubleColumn, 28, 12, 16),
        ]
        for (size, sizeClass, layout, expectedSide, expectedColGap, expectedRowGap) in cases {
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            let controller = HomeFeedNativeCollectionViewController(
                props: HomeFeedNativeCollectionViewController.Props(
                    viewModel: viewModel, scrollActions: scrollActions, layout: layout,
                    coverAspectRatio: .sixteenByNine, padGridColumnDensity: .standard,
                    horizontalSizeClass: sizeClass, prefersSoftTopScrollEdgeEffect: false,
                    bottomScrollEdgeBlurEnabled: true, usesBottomFloatingTabBar: true,
                    rootTabScrollRequest: nil, chromeTitleState: nil, style: style, actions: actions,
                    topScrollRequestID: 0, topScrollRequestIsAnimated: false, programmaticRefreshRequestID: 0))
            window.rootViewController = controller
            window.makeKeyAndVisible()
            controller.view.frame = window.bounds
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            controller.collectionView.layoutIfNeeded()

            let flow = controller.collectionView.collectionViewLayout
            let insets = controller.collectionView(controller.collectionView, layout: flow, insetForSectionAt: 0)
            let interitem = controller.collectionView(
                controller.collectionView, layout: flow, minimumInteritemSpacingForSectionAt: 0)
            let lineSpacing = controller.collectionView(
                controller.collectionView, layout: flow, minimumLineSpacingForSectionAt: 0)

            XCTAssertEqual(insets.left, expectedSide, "Left inset mismatch for \(size) \(layout)")
            XCTAssertEqual(insets.right, expectedSide, "Right inset mismatch for \(size) \(layout)")
            XCTAssertEqual(interitem, expectedColGap, "Column spacing mismatch for \(size) \(layout)")
            XCTAssertEqual(lineSpacing, expectedRowGap, "Row spacing mismatch for \(size) \(layout)")
        }
    }

    @MainActor func testVideoDetailCommentHeaderClearsDuoVerticalRailTrailingInset() {
        let cell = VideoDetailCommentHeaderNativeTableViewCell(style: .default, reuseIdentifier: "header")
        cell.frame = CGRect(x: 0, y: 0, width: 466, height: 74)
        cell.configure(
            selectedSort: .hot,
            replyCountText: "128",
            isInputDisabled: false,
            disabledPlaceholder: nil,
            horizontalPadding: 16,
            trailingPadding: AdaptiveLayoutPolicy.duoFoldedOuterVerticalRailCommentsTrailingInset,
            contentSizeCategory: .large,
            onOpenCommentComposer: {},
            selectSort: { _ in })
        cell.setNeedsLayout()
        cell.layoutIfNeeded()

        let sortButton = cell.contentView.subviews.compactMap { $0 as? UIButton }.first {
            $0.accessibilityIdentifier == "comments.sort"
        }
        XCTAssertNotNil(sortButton)
        if let sortButton {
            XCTAssertLessThanOrEqual(
                sortButton.frame.maxX,
                466 - AdaptiveLayoutPolicy.duoFoldedOuterVerticalRailCommentsTrailingInset + 0.5)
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

    @MainActor func testSharedVideoMenuFiltersUnavailableActionsAndBusyFeedback() throws {
        func actions(_ menu: UIMenu) -> [UIAction] {
            menu.children.flatMap { element -> [UIAction] in
                if let submenu = element as? UIMenu { return actions(submenu) }
                return [element as? UIAction].compactMap { $0 }
            }
        }
        let limited = HomeVideoCardMenuActions(
            canAddWatchLater: false, addToWatchLater: { _ in }, openOwnerSpace: { _ in }, onCopyText: { _, _ in })
        let anonymous = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"bvid":"BV1NoOwner","title":"No owner"}"#.utf8))
        let menu = try XCTUnwrap(HomeFeedNativeContextMenuBuilder.makeMenu(
            for: anonymous, cardMenuActions: limited, recommendationFeedback: nil))
        XCTAssertEqual(actions(menu).map(\.title), ["复制视频链接", "复制 BV 号", "分享视频"])
        XCTAssertNil(HomeFeedNativeContextMenuBuilder.makeMenu(
            for: anonymous, cardMenuActions: nil, recommendationFeedback: nil))
        let busy = HomeRecommendationFeedbackActions(
            canSubmit: false, canSynchronizeBlock: false, isBusy: true, submit: { _, _, _ in }, block: { _, _ in })
        let video = makeVideo(index: 7)
        let blocked = try XCTUnwrap(HomeFeedNativeContextMenuBuilder.makeMenu(
            for: video, cardMenuActions: limited, recommendationFeedback: busy))
        let items = actions(blocked)
        XCTAssertFalse(items.contains { $0.title == "添加到稍后再看" || $0.title == "拉黑并同步到 Bilibili" })
        let local = try XCTUnwrap(items.first { $0.title == "仅在本机屏蔽" })
        XCTAssertTrue(local.attributes.contains([.disabled, .destructive]))
        XCTAssertEqual(HomeFeedNativeContextMenuBuilder.blockTitle(for: video), "屏蔽「测试UP7」？")
    }

    @MainActor func testBiliMultipliedAlphaPreservesIntrinsicSemanticAlphaAndUpdatesOwnerAvatarBorder() throws {
        for style: UIUserInterfaceStyle in [.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let baseAlpha = UIColor.separator.resolvedColor(with: traits).cgColor.alpha
            let multiplied = UIColor.separator.biliMultipliedAlpha(0.28, traits: traits)
            XCTAssertLessThan(baseAlpha, 0.9, "UIColor.separator should carry intrinsic translucency")
            XCTAssertEqual(multiplied.cgColor.alpha, baseAlpha * 0.28, accuracy: 0.005)
            XCTAssertLessThan(
                multiplied.cgColor.alpha, 0.28,
                "biliMultipliedAlpha must multiply rather than overwrite semantic alpha")
        }

        // Verify VideoDetailActionsNativeCollectionViewCell wide owner avatar border uses multiplied alpha.
        let descStore = VideoDetailDescriptionRenderStore()
        var snapshot = descStore.snapshot
        snapshot.bvidText = "BVAlphaTest1"
        snapshot.titleText = "Alpha Test"
        snapshot.owner = VideoOwner(mid: 777, name: "测试UP", face: nil)
        snapshot.hasResolvedDetailMetadata = true
        descStore.update(snapshot)

        let spec = VideoDetailNativeActionsSpec(
            descriptionStore: descStore,
            interactionStore: VideoDetailInteractionRenderStore(),
            placeholderStore: VideoDetailPlayerPlaceholderRenderStore(),
            aid: 777,
            showsNetworkDiagnosticsButton: false,
            onFollow: {}, onLike: {}, onCoin: {}, onFavorite: {}, onTripleAction: {},
            onOpenDanmakuComposer: nil, onShowNetworkDiagnostics: {}, onRetryPlayURL: {}, onNoticeMessage: { _ in })
        let deps = AppDependencies()
        let env = VideoDetailDetailCellEnvironment(
            dependencies: deps, libraryStore: deps.libraryStore, sessionStore: deps.sessionStore,
            colorScheme: .light, appContentColorScheme: nil, appThemeTintColor: .pink, dynamicTypeSize: .large,
            actionButtonStyle: .plain, showsActionCounts: true, videoCoverAspectRatio: .defaultValue,
            standardHorizontalInset: 16, isDuoUnfoldedInnerDisplay: true, markRelatedVideoNavigation: nil,
            openVideo: nil, prewarmVideoRoute: nil, openAppURL: nil, openVideoOwnerRoute: nil,
            shouldAllowVideoRouteTap: { true }, commentContentOwnerMID: 777)
        let layout = VideoDetailNativeActionsLayoutCalculator.measure(
            spec: spec, layoutWidth: 720, standardHorizontalInset: 24, isDuoUnfoldedInnerDisplay: true,
            actionButtonStyle: .plain, showsActionCounts: true, contentSizeCategory: .large,
            isAccessibilityDynamicType: false, activeFallbackMessage: nil, activeInteractionMessage: nil)
        let cell = VideoDetailActionsNativeCollectionViewCell(frame: CGRect(x: 0, y: 0, width: 720, height: 60))
        cell.configure(
            layout: layout, spec: spec, environment: env, stateController: VideoDetailNativeActionsStateController(),
            animatedTransitions: false)
        cell.layoutIfNeeded()

        func findShapeLayers(in layer: CALayer) -> [CAShapeLayer] {
            var results: [CAShapeLayer] = []
            if let shape = layer as? CAShapeLayer { results.append(shape) }
            for sub in layer.sublayers ?? [] { results.append(contentsOf: findShapeLayers(in: sub)) }
            return results
        }

        let borderLayer = try XCTUnwrap(
            findShapeLayers(in: cell.contentView.layer).first { !$0.isHidden && abs($0.lineWidth - 0.6) < 0.05 },
            "Expected wide owner avatar CAShapeLayer border")
        let expectedAlpha = UIColor.separator.biliMultipliedAlpha(0.28, traits: cell.traitCollection).cgColor.alpha
        let actualAlpha = try XCTUnwrap(borderLayer.strokeColor?.alpha)
        XCTAssertEqual(actualAlpha, expectedAlpha, accuracy: 0.005)
        XCTAssertLessThan(actualAlpha, 0.28)
    }

    @MainActor func testBiliNativeRemoteImageLoaderHandlesSyncHitCancelReuseAndNilRetryRecovery() async throws {
        let stubImage = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12)).image { ctx in
            UIColor.systemPink.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 12, height: 12))
        }
        let testURL = try XCTUnwrap(URL(string: "https://example.com/p1-loader-test.jpg"))
        let req = BiliNativeRemoteImageRequest(
            cacheKey: "\(testURL.absoluteString)|120|3",
            primaryURL: testURL,
            fallbackURL: nil,
            scale: 3,
            targetPixelSize: 120,
            priority: .visible)

        // (a) Synchronous decoded memory hit executes inline with zero async calls.
        let asyncCallCount = OSAllocatedUnfairLock(initialState: 0)
        let syncLoader = BiliNativeRemoteImageLoader(
            memoryLookup: { url, _, _ in url == testURL ? stubImage : nil },
            asyncFetch: { _, _, _, _ in
                asyncCallCount.withLock { $0 += 1 }
                return nil
            })
        var deliveredSync: UIImage?
        var clearedSync = false
        syncLoader.load(
            req,
            hasDisplayedImage: false,
            onClear: { clearedSync = true },
            onImage: { deliveredSync = $0 })
        XCTAssertNotNil(deliveredSync)
        XCTAssertFalse(clearedSync)
        XCTAssertEqual(syncLoader.loadedKey, req.cacheKey)
        XCTAssertFalse(syncLoader.hasInFlightTask)
        XCTAssertEqual(asyncCallCount.withLock { $0 }, 0)

        // (b) cancel() resets state so re-configuring with the exact same request reloads cleanly.
        let fetchState = OSAllocatedUnfairLock(initialState: (calls: 0, returnNil: false))
        let asyncLoader = BiliNativeRemoteImageLoader(
            memoryLookup: { _, _, _ in nil },
            asyncFetch: { _, _, _, _ in
                let shouldReturnNil = fetchState.withLock { state -> Bool in
                    state.calls += 1
                    return state.returnNil
                }
                await Task.yield()
                return shouldReturnNil ? nil : stubImage
            })
        var receivedImages: [UIImage] = []
        asyncLoader.load(req, hasDisplayedImage: false, onClear: {}, onImage: { receivedImages.append($0) })
        XCTAssertEqual(asyncLoader.loadingKey, req.cacheKey)
        asyncLoader.cancel()
        XCTAssertNil(asyncLoader.loadingKey)
        XCTAssertNil(asyncLoader.loadedKey)
        XCTAssertFalse(asyncLoader.hasInFlightTask)

        asyncLoader.load(req, hasDisplayedImage: false, onClear: {}, onImage: { receivedImages.append($0) })
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(receivedImages.count, 1)
        XCTAssertEqual(asyncLoader.loadedKey, req.cacheKey)

        // (c) Returning nil (e.g. suppressed during fast fling) must NOT lock cacheKey; retry succeeds.
        let retryState = OSAllocatedUnfairLock(initialState: (calls: 0, returnNil: true))
        let retryLoader = BiliNativeRemoteImageLoader(
            memoryLookup: { _, _, _ in nil },
            asyncFetch: { _, _, _, _ in
                let shouldReturnNil = retryState.withLock { state -> Bool in
                    state.calls += 1
                    return state.returnNil
                }
                await Task.yield()
                return shouldReturnNil ? nil : stubImage
            })
        var retryDelivered: UIImage?
        retryLoader.load(req, hasDisplayedImage: false, onClear: {}, onImage: { retryDelivered = $0 })
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(retryDelivered)
        XCTAssertNil(retryLoader.loadingKey)
        XCTAssertNil(retryLoader.loadedKey)

        retryState.withLock { $0.returnNil = false }
        retryLoader.load(req, hasDisplayedImage: false, onClear: {}, onImage: { retryDelivered = $0 })
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNotNil(retryDelivered)
        XCTAssertEqual(retryLoader.loadedKey, req.cacheKey)
        XCTAssertEqual(retryState.withLock { $0.calls }, 2)
    }

    @MainActor func testHomeFeedNativeCoverViewRetriesAfterNilSuppressionResult() async throws {
        let coverView = HomeFeedNativeCoverView(frame: CGRect(x: 0, y: 0, width: 180, height: 100))
        let stubImage = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 16)).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 16))
        }
        let state = OSAllocatedUnfairLock(initialState: (calls: 0, returnNil: true))
        coverView.setImageLoaderForTesting(
            BiliNativeRemoteImageLoader(
                memoryLookup: { _, _, _ in nil },
                asyncFetch: { _, _, _, _ in
                    let shouldReturnNil = state.withLock { s -> Bool in
                        s.calls += 1
                        return s.returnNil
                    }
                    await Task.yield()
                    return shouldReturnNil ? nil : stubImage
                }))
        let url = try XCTUnwrap(URL(string: "https://example.com/home-cover-retry.jpg"))
        let req = HomeFeedNativeCoverRequest(
            primaryURL: url, fallbackURL: nil, targetPixelSize: 360, displayScale: 3,
            cacheKey: "\(url.absoluteString)|360|3")
        let style = makeStyleSnapshot()

        coverView.configure(
            request: req, viewText: "1.2万", durationText: "03:05", allowsViewCount: true, allowsDuration: true,
            metadataInset: 8, style: style)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(coverView.displayedImageForTesting)

        state.withLock { $0.returnNil = false }
        coverView.configure(
            request: req, viewText: "1.2万", durationText: "03:05", allowsViewCount: true, allowsDuration: true,
            metadataInset: 8, style: style)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNotNil(coverView.displayedImageForTesting)
        XCTAssertEqual(state.withLock { $0.calls }, 2)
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
