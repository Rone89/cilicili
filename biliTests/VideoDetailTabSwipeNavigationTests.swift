import SwiftUI
import UIKit
import XCTest

@testable import bili

final class VideoDetailTabSwipeNavigationTests: XCTestCase {
    private func makeUserDefaults() -> UserDefaults {
        let suiteName = "cc.bili.tests.videoDetailTabSwipe.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        return defaults
    }
    @MainActor func testSwipeTabSwitchSettingDefaultsOnPersistsAndSyncsRuntimeSnapshot() async {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(store)
        XCTAssertTrue(LibraryStore.defaultVideoDetailSwipeTabSwitchEnabled)
        XCTAssertTrue(store.videoDetailSwipeTabSwitchEnabled)
        XCTAssertTrue(runtime.swipeTabSwitchEnabled)
        store.setVideoDetailSwipeTabSwitchEnabled(false)
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertFalse(store.videoDetailSwipeTabSwitchEnabled)
        XCTAssertFalse(runtime.swipeTabSwitchEnabled)
        XCTAssertFalse(LibraryStore(userDefaults: defaults).videoDetailSwipeTabSwitchEnabled)
        store.setVideoDetailSwipeTabSwitchEnabled(true)
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertTrue(runtime.swipeTabSwitchEnabled)
        XCTAssertTrue(LibraryStore(userDefaults: defaults).videoDetailSwipeTabSwitchEnabled)
    }
    @MainActor func testDefaultContentTabSettingDefaultsToDetailAndPersists() {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(LibraryStore.defaultVideoDetailDefaultContentTab, .detail)
        XCTAssertEqual(store.videoDetailDefaultContentTab, .detail)
        XCTAssertEqual(LibraryStore.storedVideoDetailDefaultContentTab(in: defaults), .detail)
        store.setVideoDetailDefaultContentTab(.comments)
        XCTAssertEqual(store.videoDetailDefaultContentTab, .comments)
        XCTAssertEqual(LibraryStore.storedVideoDetailDefaultContentTab(in: defaults), .comments)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).videoDetailDefaultContentTab, .comments)
        store.setVideoDetailDefaultContentTab(.detail)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).videoDetailDefaultContentTab, .detail)
    }
    func testResolveInitialContentTabRespectsDefaultExplicitAndCommentAnchor() {
        XCTAssertEqual(VideoDetailViewPresentationState.resolveInitialContentTab(defaultTab: .detail), .detail)
        XCTAssertEqual(VideoDetailViewPresentationState.resolveInitialContentTab(defaultTab: .comments), .comments)
        XCTAssertEqual(
            VideoDetailViewPresentationState.resolveInitialContentTab(explicitTab: .detail, defaultTab: .comments),
            .detail)
        XCTAssertEqual(
            VideoDetailViewPresentationState.resolveInitialContentTab(
                explicitTab: .detail, initialCommentAnchor: VideoCommentAnchor(rootID: 123, secondaryID: nil),
                defaultTab: .detail), .comments)
    }
    func testCommentSheetPresentationPolicyLayeredDetents() {
        let primary = CommentSheetPresentationPolicy.detents(
            limitsMaxHeight: true, verticalSizeClass: .regular, videoDetailMaxHeight: nil, sheetLevel: .primary)
        XCTAssertEqual(primary.detents, [.fraction(0.72), .large])
        XCTAssertEqual(primary.initial, .fraction(0.72))
        let secondary = CommentSheetPresentationPolicy.detents(
            limitsMaxHeight: true, verticalSizeClass: .regular, videoDetailMaxHeight: nil, sheetLevel: .secondary)
        XCTAssertEqual(secondary.detents, [.fraction(0.80), .large])
        XCTAssertEqual(secondary.initial, .fraction(0.80))
        let videoStandard = CommentSheetPresentationPolicy.detents(
            limitsMaxHeight: true, verticalSizeClass: .regular, videoDetailMaxHeight: 540, containerHeight: 956)
        // Below-player sheets remain below the video even when their contents scroll.
        XCTAssertEqual(videoStandard.detents, [.height(540)])
        XCTAssertEqual(videoStandard.initial, .height(540))
        let videoNarrow = CommentSheetPresentationPolicy.detents(
            limitsMaxHeight: true, verticalSizeClass: .regular, videoDetailMaxHeight: 240, containerHeight: 956)
        XCTAssertEqual(videoNarrow.detents, [.fraction(0.56)])
        XCTAssertEqual(videoNarrow.initial, .fraction(0.56))
        let videoUltraWide = CommentSheetPresentationPolicy.detents(
            limitsMaxHeight: true, verticalSizeClass: .regular, videoDetailMaxHeight: 900, containerHeight: 956)
        XCTAssertEqual(videoUltraWide.detents, [.height(900)])
    }
    func testCompactSelectionDetentsAdaptToItemCount() {
        let shortParts = VideoDetailSheetHeightPolicy.compactSelectionDetents(
            itemCount: 2, belowVideoMaxHeight: 580, containerHeight: 956)
        XCTAssertEqual(shortParts.detents, [.height(240)])
        let longParts = VideoDetailSheetHeightPolicy.compactSelectionDetents(
            itemCount: 20, belowVideoMaxHeight: 580, containerHeight: 956)
        XCTAssertEqual(longParts.detents, [.height(580)])
        XCTAssertEqual(longParts.initial, .height(580))
        let unconstrained = VideoDetailSheetHeightPolicy.compactSelectionDetents(
            itemCount: 20, belowVideoMaxHeight: nil, containerHeight: 956)
        XCTAssertTrue(unconstrained.detents.contains(.large))
    }
    func testSystemBackGesturePolicyGatesGlobalSwipeBackToDetailTabOnlyWhenEnabled() {
        // Feature OFF: existing behavior preserved on both tabs for rightward drags,
        // while vertical/leftward content pans are rejected so scroll priority stays safe.
        XCTAssertTrue(
            VideoDetailTabSwipeNavigationPolicy.allowsSystemBackGesture(
                swipeTabSwitchEnabled: false, selectedTab: .detail))
        XCTAssertTrue(
            VideoDetailTabSwipeNavigationPolicy.allowsSystemBackGesture(
                swipeTabSwitchEnabled: false, selectedTab: .comments))
        XCTAssertTrue(
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: false, selectedTab: .comments, velocity: CGPoint(x: 420, y: 0)))
        XCTAssertFalse(
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: false, selectedTab: .detail, velocity: CGPoint(x: 0, y: 320)))
        XCTAssertTrue(
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: false, selectedTab: .detail, velocity: .zero, translation: .zero))
        // Feature ON: ONLY `.detail` (`简介`) allows global/edge swipe-back.
        XCTAssertTrue(
            VideoDetailTabSwipeNavigationPolicy.allowsSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .detail))
        XCTAssertFalse(
            VideoDetailTabSwipeNavigationPolicy.allowsSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .comments))
        // On `.detail`, rightward pan begins back gesture, while leftward pan yields immediately to tab switch.
        XCTAssertTrue(
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .detail, velocity: CGPoint(x: 360, y: 20)))
        XCTAssertFalse(
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .detail, velocity: CGPoint(x: -360, y: 20)))
        XCTAssertFalse(
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .detail, velocity: CGPoint(x: 40, y: 300)))
        // On `.detail`, slow deliberate right drag with noisy low velocity falls back to translation.
        XCTAssertTrue(
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .detail, velocity: CGPoint(x: 10, y: 18),
                translation: CGPoint(x: 16, y: 4)))
        // On `.detail`, zero-velocity initial samples fall back to translation direction,
        // and unpopulated zero probes succeed for both edge and global content pop recognizers
        // (iOS 26/27 `_UIParallaxTransitionPanGestureRecognizer` already gates rightward motion).
        XCTAssertTrue(
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .detail, velocity: .zero, translation: CGPoint(x: 12, y: 2)))
        XCTAssertTrue(
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .detail, velocity: .zero, translation: .zero,
                isEdgeBackGesture: true))
        XCTAssertTrue(
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .detail, velocity: .zero, translation: .zero,
                isEdgeBackGesture: false))
        XCTAssertFalse(
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .detail, velocity: .zero, translation: CGPoint(x: -12, y: 2)))
        XCTAssertFalse(
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .detail, velocity: .zero, translation: CGPoint(x: 2, y: 14)))
        // On `.comments`, neither direction may trigger system back.
        XCTAssertFalse(
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .comments, velocity: CGPoint(x: 500, y: 0)))
        XCTAssertFalse(
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .comments, velocity: CGPoint(x: -500, y: 0)))
    }
    func testHorizontalTabSwipeDirectionAxisBiasCommitAndZeroJumpHandoff() {
        // Direction & axis bias
        XCTAssertEqual(
            VideoDetailTabSwipeNavigationPolicy.targetTab(
                forSwipeFrom: .detail, velocity: CGPoint(x: -240, y: 40), translation: .zero), .comments)
        XCTAssertNil(
            VideoDetailTabSwipeNavigationPolicy.targetTab(
                forSwipeFrom: .detail, velocity: CGPoint(x: 240, y: 10), translation: .zero),
            "Rightward drag on detail must yield to global swipe-back")
        XCTAssertEqual(
            VideoDetailTabSwipeNavigationPolicy.targetTab(
                forSwipeFrom: .comments, velocity: CGPoint(x: 240, y: -30), translation: .zero), .detail)
        XCTAssertNil(
            VideoDetailTabSwipeNavigationPolicy.targetTab(
                forSwipeFrom: .comments, velocity: CGPoint(x: -240, y: 0), translation: .zero))
        XCTAssertNil(
            VideoDetailTabSwipeNavigationPolicy.targetTab(
                forSwipeFrom: .detail, velocity: CGPoint(x: -100, y: 120), translation: .zero),
            "Mostly vertical drag must yield to scroll view")
        // Clamping
        XCTAssertEqual(
            VideoDetailTabSwipeNavigationPolicy.clampedDragOffset(for: 50, from: .detail, containerWidth: 400), 0)
        XCTAssertEqual(
            VideoDetailTabSwipeNavigationPolicy.clampedDragOffset(for: -500, from: .detail, containerWidth: 400), -400)
        XCTAssertEqual(
            VideoDetailTabSwipeNavigationPolicy.clampedDragOffset(for: -40, from: .comments, containerWidth: 400), 0)
        XCTAssertEqual(
            VideoDetailTabSwipeNavigationPolicy.clampedDragOffset(for: 520, from: .comments, containerWidth: 400), 400)
        // Commit thresholds: distance, flick, opposite-flick cancel
        XCTAssertTrue(
            VideoDetailTabSwipeNavigationPolicy.shouldCommitTabSwitch(
                from: .detail, translationX: -120, velocityX: -80, containerWidth: 400))
        XCTAssertFalse(
            VideoDetailTabSwipeNavigationPolicy.shouldCommitTabSwitch(
                from: .detail, translationX: -120, velocityX: 220, containerWidth: 400))
        XCTAssertTrue(
            VideoDetailTabSwipeNavigationPolicy.shouldCommitTabSwitch(
                from: .detail, translationX: -30, velocityX: -450, containerWidth: 400))
        XCTAssertTrue(
            VideoDetailTabSwipeNavigationPolicy.shouldCommitTabSwitch(
                from: .comments, translationX: 110, velocityX: 50, containerWidth: 400))
        XCTAssertFalse(
            VideoDetailTabSwipeNavigationPolicy.shouldCommitTabSwitch(
                from: .comments, translationX: 60, velocityX: 50, containerWidth: 400))
        // Continuous edge-to-edge page geometry during `.detail -> .comments` and `.comments -> .detail` drags
        let width: CGFloat = 400
        let detailDragOffset: CGFloat = -140
        let detailX = VideoDetailTabSwipeNavigationPolicy.pageOffsetX(
            for: .detail, selection: .detail, dragOffset: detailDragOffset, isTransitionActive: true,
            containerWidth: width)
        let commentsX = VideoDetailTabSwipeNavigationPolicy.pageOffsetX(
            for: .comments, selection: .detail, dragOffset: detailDragOffset, isTransitionActive: true,
            containerWidth: width)
        XCTAssertEqual(detailX, -140, accuracy: 0.001)
        XCTAssertEqual(commentsX, 260, accuracy: 0.001)
        XCTAssertEqual(commentsX - detailX, width, accuracy: 0.001)
        let commentsDragOffset: CGFloat = 150
        let detailX2 = VideoDetailTabSwipeNavigationPolicy.pageOffsetX(
            for: .detail, selection: .comments, dragOffset: commentsDragOffset, isTransitionActive: true,
            containerWidth: width)
        let commentsX2 = VideoDetailTabSwipeNavigationPolicy.pageOffsetX(
            for: .comments, selection: .comments, dragOffset: commentsDragOffset, isTransitionActive: true,
            containerWidth: width)
        XCTAssertEqual(detailX2, -250, accuracy: 0.001)
        XCTAssertEqual(commentsX2, 150, accuracy: 0.001)
        XCTAssertEqual(commentsX2 - detailX2, width, accuracy: 0.001)
    }
    @MainActor func testTabSwipeDriverUpdatesSlideTransformsVisibilityAndShieldsStaleSync() {
        let driver = VideoDetailTabSwipeDriver()
        let detailSlide = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let detailScroll = UIScrollView(frame: detailSlide.bounds)
        let detailHosting = UIView(frame: detailSlide.bounds)
        let commentsSlide = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let commentsTable = UIScrollView(frame: commentsSlide.bounds)
        var alignedDetailOffset, alignedCommentsOffset: CGFloat?
        driver.registerDetailViews(
            slideView: detailSlide, scrollView: detailScroll, hostingView: detailHosting, isActive: true,
            alignScrollOffset: { alignedDetailOffset = $0 })
        driver.registerCommentsViews(
            slideView: commentsSlide, tableView: commentsTable, isActive: false,
            alignScrollOffset: { alignedCommentsOffset = $0 })
        XCTAssertFalse(detailSlide.isHidden)
        XCTAssertTrue(detailSlide.isUserInteractionEnabled)
        XCTAssertTrue(commentsSlide.isHidden)
        XCTAssertFalse(commentsSlide.isUserInteractionEnabled)
        XCTAssertTrue(driver.canAnimateInteractiveSwipe(to: .comments))
        // Drag start aligns incoming comments offset directly without SwiftUI rebuilds.
        driver.beginInteractiveDrag(from: .detail, to: .comments, containerWidth: 400, targetScrollOffset: 184)
        XCTAssertTrue(driver.isTransitionActive)
        XCTAssertEqual(alignedCommentsOffset, 184)
        XCTAssertFalse(detailSlide.isHidden)
        XCTAssertFalse(commentsSlide.isHidden)
        XCTAssertFalse(detailSlide.isUserInteractionEnabled)
        XCTAssertFalse(commentsSlide.isUserInteractionEnabled)
        XCTAssertEqual(detailSlide.transform.tx, 0, accuracy: 0.001)
        XCTAssertEqual(commentsSlide.transform.tx, 400, accuracy: 0.001)
        // 120Hz drag update moves only the two UIKit GPU translation matrices.
        driver.updateInteractiveDrag(offset: -140, from: .detail, containerWidth: 400)
        XCTAssertEqual(detailSlide.transform.tx, -140, accuracy: 0.001)
        XCTAssertEqual(commentsSlide.transform.tx, 260, accuracy: 0.001)
        // Commit glide and finalize synchronously to verify completion state + stale-update shield.
        var committedCount = 0
        driver.finishInteractiveDrag(
            shouldCommit: true, from: .detail, to: .comments, currentOffset: -140, velocityX: -620, containerWidth: 400
        ) { committedCount += 1 }
        driver.finalizeActiveAnimatorImmediatelyIfNeeded()
        XCTAssertEqual(committedCount, 1)
        XCTAssertFalse(driver.isTransitionActive)
        XCTAssertTrue(detailSlide.isHidden)
        XCTAssertFalse(commentsSlide.isHidden)
        XCTAssertTrue(commentsSlide.isUserInteractionEnabled)
        XCTAssertEqual(detailSlide.transform, .identity)
        XCTAssertEqual(commentsSlide.transform, .identity)
        // Stale SwiftUI updateUIView reporting old `detail = true` must not flash detail back on screen.
        driver.registerDetailViews(
            slideView: detailSlide, scrollView: detailScroll, hostingView: detailHosting, isActive: true,
            alignScrollOffset: { alignedDetailOffset = $0 })
        XCTAssertTrue(detailSlide.isHidden)
        // Once SwiftUI catches up and syncs `.comments`, steady state stays locked on `.comments`.
        driver.syncSteadyStateVisibility(selectedTab: .comments)
        XCTAssertTrue(detailSlide.isHidden)
        XCTAssertFalse(commentsSlide.isHidden)
        // Cancelled right-swipe from `.comments` returns to `.comments` without invoking commit.
        driver.beginInteractiveDrag(from: .comments, to: .detail, containerWidth: 400, targetScrollOffset: 92)
        XCTAssertEqual(alignedDetailOffset, 92)
        driver.updateInteractiveDrag(offset: 60, from: .comments, containerWidth: 400)
        XCTAssertEqual(detailSlide.transform.tx, -340, accuracy: 0.001)
        XCTAssertEqual(commentsSlide.transform.tx, 60, accuracy: 0.001)
        driver.finishInteractiveDrag(
            shouldCommit: false, from: .comments, to: .detail, currentOffset: 60, velocityX: 40, containerWidth: 400
        ) { committedCount += 1 }
        driver.finalizeActiveAnimatorImmediatelyIfNeeded()
        XCTAssertEqual(committedCount, 1)
        XCTAssertTrue(detailSlide.isHidden)
        XCTAssertTrue(detailSlide.accessibilityElementsHidden)
        XCTAssertFalse(commentsSlide.isHidden)
        XCTAssertFalse(commentsSlide.accessibilityElementsHidden)
        XCTAssertTrue(commentsSlide.isUserInteractionEnabled)
        // Committing `.comments -> .detail` exposes `.detail` immediately as `effectiveSelectedTab`
        // during the spring settle tail so an immediate global right-swipe back is never dropped.
        driver.beginInteractiveDrag(from: .comments, to: .detail, containerWidth: 400, targetScrollOffset: 0)
        driver.updateInteractiveDrag(offset: 160, from: .comments, containerWidth: 400)
        driver.finishInteractiveDrag(
            shouldCommit: true, from: .comments, to: .detail, currentOffset: 160, velocityX: 620, containerWidth: 400
        ) { committedCount += 1 }
        XCTAssertEqual(
            driver.effectiveSelectedTab(fallback: .comments), .detail,
            "Spring settle tail toward detail must already report `.detail` for follow-up global swipe-back")
        driver.finalizeActiveAnimatorImmediatelyIfNeeded()
        XCTAssertEqual(committedCount, 2)
        XCTAssertFalse(detailSlide.isHidden)
        XCTAssertFalse(detailSlide.accessibilityElementsHidden)
        XCTAssertTrue(commentsSlide.isHidden)
        XCTAssertTrue(commentsSlide.accessibilityElementsHidden)
        XCTAssertTrue(commentsTable.isHidden)
        XCTAssertTrue(commentsTable.accessibilityElementsHidden)
        // Confirming `.detail` first must NOT drop the shield for `.comments`: a stale
        // comments updateUIView reporting `isActive: true` must stay hidden until comments confirms `false`.
        driver.syncSteadyStateVisibility(selectedTab: .detail)
        driver.registerDetailViews(
            slideView: detailSlide, scrollView: detailScroll, hostingView: detailHosting, isActive: true)
        driver.registerCommentsViews(slideView: commentsSlide, tableView: commentsTable, isActive: true)
        XCTAssertTrue(commentsSlide.isHidden)
        XCTAssertTrue(commentsSlide.accessibilityElementsHidden)
        XCTAssertTrue(commentsTable.isHidden)
        // Once comments confirms `false`, steady state stays clean and unlocked.
        driver.registerCommentsViews(slideView: commentsSlide, tableView: commentsTable, isActive: false)
        XCTAssertTrue(commentsSlide.isHidden)
        XCTAssertTrue(commentsTable.isHidden)
    }
    @MainActor func testHorizontalSwipeControllerScrollFailureRequirementAndBackArbitration() throws {
        let defaults = makeUserDefaults()
        let libraryStore = LibraryStore(userDefaults: defaults)
        libraryStore.setVideoDetailSwipeTabSwitchEnabled(true)
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(libraryStore)
        let dependencies = AppDependencies()
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(#"{"bvid":"BVSwipeTabTest1","title":"左右滑切页测试","dimension":{"width":1920,"height":1080}}"#.utf8))
        let viewModel = VideoDetailViewModel(
            seedVideo: video, api: dependencies.api, libraryStore: libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
        var selectedTab: VideoDetailContentTab = .detail
        let tabBinding = Binding<VideoDetailContentTab>(get: { selectedTab }, set: { selectedTab = $0 })
        let bridge = VideoDetailRotationBridgeViewController(
            initialVideo: video, viewModel: viewModel, runtimeSettings: runtime, dependencies: dependencies,
            openVideoOwnerRoute: nil, selectedContentTab: tabBinding, onShowNetworkDiagnostics: {},
            onShowFavoriteFolders: {}, onShowCoinPicker: {}, onOpenCommentComposer: { _ in }, onShowDanmakuSettings: {},
            onPresentPlayerMoreControls: { _, _ in }, onDismissPlayerMoreControls: {}, onReply: { _ in },
            onSystemChromeVisibilityChange: { _ in }, onNavigateBack: {})
        defer {
            bridge.prepareForDismantle()
            viewModel.stopPlaybackForNavigation()
        }
        let root = UIViewController()
        let navigationController = UINavigationController(rootViewController: root)
        navigationController.pushViewController(bridge, animated: false)
        bridge.loadViewIfNeeded()
        let contentPopGesture = try XCTUnwrap(navigationController.interactiveContentPopGestureRecognizer)
        let edgePopGesture = try XCTUnwrap(navigationController.interactivePopGestureRecognizer)
        // When switched to `.comments`, system back gestures must not begin.
        selectedTab = .comments
        bridge.updateSelectedContentTab(tabBinding)
        XCTAssertFalse(bridge.gestureRecognizerShouldBegin(contentPopGesture))
        XCTAssertFalse(bridge.gestureRecognizerShouldBegin(edgePopGesture))
        // Horizontal swipe controller yields to horizontally scrollable inner scroll views
        // (such as PGC episode strips) while claiming priority over vertical-only scroll views.
        let hostView = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let verticalScroll = UIScrollView(frame: CGRect(x: 0, y: 240, width: 400, height: 560))
        verticalScroll.contentSize = CGSize(width: 400, height: 1800)
        hostView.addSubview(verticalScroll)
        let horizontalScroll = UIScrollView(frame: CGRect(x: 0, y: 240, width: 400, height: 80))
        horizontalScroll.contentSize = CGSize(width: 1200, height: 80)
        hostView.addSubview(horizontalScroll)
        let driver = VideoDetailTabSwipeDriver()
        let controller = VideoDetailHorizontalTabSwipeController(
            driver: driver, isEnabled: { true }, currentTab: { selectedTab },
            playerFrame: { CGRect(x: 0, y: 0, width: 400, height: 225) },
            contentFrame: { CGRect(x: 0, y: 0, width: 400, height: 800) }, onPrepareTargetScrollOffset: { _ in nil },
            onCommitTab: { selectedTab = $0 })
        controller.attach(to: hostView)
        XCTAssertTrue(
            controller.gestureRecognizer(
                controller.panGestureRecognizer, shouldBeRequiredToFailBy: verticalScroll.panGestureRecognizer))
        XCTAssertFalse(
            controller.gestureRecognizer(
                controller.panGestureRecognizer, shouldBeRequiredToFailBy: horizontalScroll.panGestureRecognizer))
        // Only the left-edge `edgePopGesture` (`interactivePopGestureRecognizer`) requires vertical
        // scroll views to fail first on `.detail` (it fails in <1 frame for non-edge touches).
        // Full-screen `contentPopGesture` must NOT impose `shouldBeRequiredToFailBy` on vertical
        // scroll views, or slow vertical drags stall 175–400ms waiting on iOS's parallax pan.
        let detailVerticalScroll = UIScrollView(frame: CGRect(x: 0, y: 240, width: 400, height: 560))
        detailVerticalScroll.contentSize = CGSize(width: 400, height: 1800)
        bridge.view.addSubview(detailVerticalScroll)
        let detailHorizontalScroll = UIScrollView(frame: CGRect(x: 0, y: 240, width: 400, height: 80))
        detailHorizontalScroll.contentSize = CGSize(width: 1200, height: 80)
        bridge.view.addSubview(detailHorizontalScroll)
        XCTAssertFalse(
            bridge.gestureRecognizer(
                edgePopGesture, shouldBeRequiredToFailBy: detailVerticalScroll.panGestureRecognizer),
            "Comments tab disables system back, so comments vertical scroll must not wait on it")
        XCTAssertFalse(
            bridge.gestureRecognizer(
                contentPopGesture, shouldBeRequiredToFailBy: detailVerticalScroll.panGestureRecognizer),
            "Comments tab disables system back, so comments vertical scroll must not wait on it")
        selectedTab = .detail
        bridge.updateSelectedContentTab(tabBinding)
        XCTAssertTrue(
            bridge.gestureRecognizer(
                edgePopGesture, shouldBeRequiredToFailBy: detailVerticalScroll.panGestureRecognizer))
        XCTAssertFalse(
            bridge.gestureRecognizer(
                edgePopGesture, shouldBeRequiredToFailBy: detailHorizontalScroll.panGestureRecognizer))
        XCTAssertFalse(
            bridge.gestureRecognizer(
                contentPopGesture, shouldBeRequiredToFailBy: detailVerticalScroll.panGestureRecognizer),
            "Full-screen content pop must not block slow vertical scrolling via shouldBeRequiredToFailBy")
        XCTAssertFalse(
            bridge.gestureRecognizer(
                contentPopGesture, shouldBeRequiredToFailBy: detailHorizontalScroll.panGestureRecognizer))
        // System back gestures must NEVER recognize simultaneously with SwiftUI's private
        // `UIKitGestureRecognizer` (simulated by a custom UIGestureRecognizer subclass),
        // taps, long-presses, or scroll pans — otherwise a right swipe over a full-width
        // related video row fails to cancel the SwiftUI Button and opens the related video.
        final class SimulatedSwiftUIButtonGestureRecognizer: UIGestureRecognizer {}
        let simulatedSwiftUIGesture = SimulatedSwiftUIButtonGestureRecognizer()
        let tapGesture = UITapGestureRecognizer()
        let longPressGesture = UILongPressGestureRecognizer()
        XCTAssertFalse(
            bridge.gestureRecognizer(contentPopGesture, shouldRecognizeSimultaneouslyWith: simulatedSwiftUIGesture))
        XCTAssertFalse(
            bridge.gestureRecognizer(edgePopGesture, shouldRecognizeSimultaneouslyWith: simulatedSwiftUIGesture))
        XCTAssertFalse(bridge.gestureRecognizer(contentPopGesture, shouldRecognizeSimultaneouslyWith: tapGesture))
        XCTAssertFalse(bridge.gestureRecognizer(contentPopGesture, shouldRecognizeSimultaneouslyWith: longPressGesture))
        XCTAssertFalse(
            bridge.gestureRecognizer(
                contentPopGesture, shouldRecognizeSimultaneouslyWith: detailVerticalScroll.panGestureRecognizer))
    }
    @MainActor func testContentTapGuardBlocksDragsAndCancelledBackGesturesWithoutBlockingNormalTaps() {
        var clock: TimeInterval = 100.0
        let tapGuard = VideoDetailContentTapGuard(now: { clock })
        let driver = VideoDetailTabSwipeDriver()
        tapGuard.attach(tabSwipeDriver: driver)
        // 1. Normal tap with minor finger jitter is always allowed.
        tapGuard.beginTouch()
        tapGuard.recordTouchMovement(maxHorizontalTravel: 4, maxTotalTravel: 5)
        tapGuard.endTouch()
        XCTAssertTrue(tapGuard.shouldAllowContentTap())
        // 2. Short rightward drag (> 10pt) over a full-width related video row blocks
        //    the trailing touch-up action, even if no pan recognizer claimed the gesture.
        tapGuard.beginTouch()
        tapGuard.recordTouchMovement(maxHorizontalTravel: 12, maxTotalTravel: 12.5)
        XCTAssertFalse(tapGuard.shouldAllowContentTap())
        tapGuard.endTouch()
        XCTAssertFalse(tapGuard.shouldAllowContentTap())
        // 3. A brand-new intentional tap right after a drag (50ms later) works immediately.
        clock += 0.05
        tapGuard.beginTouch()
        tapGuard.recordTouchMovement(maxHorizontalTravel: 2, maxTotalTravel: 3)
        tapGuard.endTouch()
        XCTAssertTrue(tapGuard.shouldAllowContentTap())
        // 4. Slightly diagonal drag exceeding total travel (> 14pt) also blocks accidental tap.
        clock += 0.5
        tapGuard.beginTouch()
        tapGuard.recordTouchMovement(maxHorizontalTravel: 9, maxTotalTravel: 15)
        tapGuard.endTouch()
        XCTAssertFalse(tapGuard.shouldAllowContentTap())
        clock += 0.30
        XCTAssertTrue(
            tapGuard.shouldAllowContentTap(), "Post-drag cooldown expires cleanly for VoiceOver/programmatic activation"
        )
        // 5. Active system back gesture blocks taps throughout the gesture and its 0.25s tail,
        //    while a fresh tap after the back gesture finishes is allowed immediately.
        tapGuard.markSystemBackGestureShouldBegin()
        XCTAssertFalse(tapGuard.shouldAllowContentTap())
        tapGuard.setSystemBackGestureActive(true)
        XCTAssertFalse(tapGuard.shouldAllowContentTap())
        clock += 1.0
        XCTAssertFalse(
            tapGuard.shouldAllowContentTap(), "Must stay suppressed beyond 0.45s while interactive pop is still held")
        tapGuard.setSystemBackGestureActive(false)
        XCTAssertFalse(
            tapGuard.shouldAllowContentTap(), "Immediate trailing touch-up after cancelled back gesture stays blocked")
        clock += 0.06
        tapGuard.beginTouch()
        tapGuard.endTouch()
        XCTAssertTrue(
            tapGuard.shouldAllowContentTap(), "Fresh tap after cancelled back gesture settles must succeed immediately")
        // 6. Active horizontal tab swipe transition blocks taps until completion.
        let detailSlide = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let detailScroll = UIScrollView(frame: detailSlide.bounds)
        let commentsSlide = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let commentsTable = UIScrollView(frame: commentsSlide.bounds)
        driver.registerDetailViews(slideView: detailSlide, scrollView: detailScroll, hostingView: nil, isActive: true)
        driver.registerCommentsViews(slideView: commentsSlide, tableView: commentsTable, isActive: false)
        driver.beginInteractiveDrag(from: .detail, to: .comments, containerWidth: 400, targetScrollOffset: nil)
        XCTAssertFalse(tapGuard.shouldAllowContentTap())
        driver.resetImmediately()
        XCTAssertTrue(tapGuard.shouldAllowContentTap())
    }
    @MainActor func testTwoColumnSplitAllowsGlobalSwipeBackOutsidePlayerEvenWhenSelectedTabIsComments() throws {
        let defaults = makeUserDefaults()
        let libraryStore = LibraryStore(userDefaults: defaults)
        libraryStore.setVideoDetailSwipeTabSwitchEnabled(true)
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(libraryStore)
        let dependencies = AppDependencies()
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(#"{"bvid":"BVDuoSplitSwipeBack1","title":"双栏全局右滑返回测试","dimension":{"width":1920,"height":1080}}"#.utf8))
        let viewModel = VideoDetailViewModel(
            seedVideo: video, api: dependencies.api, libraryStore: libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
        var selectedTab: VideoDetailContentTab = .comments
        let tabBinding = Binding<VideoDetailContentTab>(get: { selectedTab }, set: { selectedTab = $0 })
        let bridge = VideoDetailRotationBridgeViewController(
            initialVideo: video, viewModel: viewModel, runtimeSettings: runtime, dependencies: dependencies,
            openVideoOwnerRoute: nil, selectedContentTab: tabBinding, onShowNetworkDiagnostics: {},
            onShowFavoriteFolders: {}, onShowCoinPicker: {}, onOpenCommentComposer: { _ in }, onShowDanmakuSettings: {},
            onPresentPlayerMoreControls: { _, _ in }, onDismissPlayerMoreControls: {}, onReply: { _ in },
            onSystemChromeVisibilityChange: { _ in }, onNavigateBack: {})
        defer {
            bridge.prepareForDismantle()
            viewModel.stopPlaybackForNavigation()
        }
        let root = UIViewController()
        let navigationController = UINavigationController(rootViewController: root)
        navigationController.pushViewController(bridge, animated: false)
        bridge.loadViewIfNeeded()
        let contentController = try XCTUnwrap(
            bridge.children.compactMap { $0 as? VideoDetailSwiftUIContainerViewController }.first)
        let splitLayout = contentController.contentModel.layout(
            in: CGSize(width: 951, height: 669), safeAreaTop: 0, safeAreaBottom: 0, safeAreaLeading: 0,
            safeAreaTrailing: 0, horizontalSizeClass: .regular, rotationCoordinator: contentController.rotationCoordinator)
        contentController.contentModel.synchronize(layout: splitLayout)
        XCTAssertEqual(splitLayout.adaptiveMode, .twoColumnSplit)
        XCTAssertTrue(contentController.isTwoColumnSplitActive)
        let contentPopGesture = try XCTUnwrap(navigationController.interactiveContentPopGestureRecognizer)
        let edgePopGesture = try XCTUnwrap(navigationController.interactivePopGestureRecognizer)
        XCTAssertTrue(
            bridge.gestureRecognizerShouldBegin(contentPopGesture),
            "双栏模式下即使选中的逻辑 tab 为评论，也应允许 iOS 原生全局右滑返回")
        XCTAssertTrue(bridge.gestureRecognizerShouldBegin(edgePopGesture))
        XCTAssertTrue(contentController.playerFrame.contains(CGPoint(x: 200, y: 150)))
        XCTAssertFalse(contentController.playerFrame.contains(CGPoint(x: 200, y: 500)))
        XCTAssertFalse(contentController.playerFrame.contains(CGPoint(x: 800, y: 200)))
        XCTAssertFalse(
            VideoDetailContentSheetPolicy.shouldBeginVerticalPan(
                velocity: CGPoint(x: 320, y: 20), translation: CGPoint(x: 24, y: 2)),
            "横向右滑手势应由纵向滚动容器让渡给系统全局右滑返回")
    }
    @MainActor func testDefaultCommentsTabReversesSwipeOrderAndAllowsGlobalSwipeBackOnComments() async throws {
        let defaults = makeUserDefaults()
        let libraryStore = LibraryStore(userDefaults: defaults)
        libraryStore.setVideoDetailSwipeTabSwitchEnabled(true)
        libraryStore.setVideoDetailDefaultContentTab(.comments)
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(libraryStore)
        XCTAssertEqual(runtime.defaultContentTab, .comments)
        XCTAssertEqual(VideoDetailTabSwipeNavigationPolicy.orderedTabs(defaultContentTab: .detail), [.detail, .comments])
        XCTAssertEqual(
            VideoDetailTabSwipeNavigationPolicy.orderedTabs(defaultContentTab: .comments), [.comments, .detail])
        // Policy: when defaultContentTab is `.comments`, `.comments` owns global right-swipe back
        // and swipes left to `.detail`; `.detail` swipes right back to `.comments` and disables system back.
        XCTAssertTrue(
            VideoDetailTabSwipeNavigationPolicy.allowsSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .comments, defaultContentTab: .comments))
        XCTAssertFalse(
            VideoDetailTabSwipeNavigationPolicy.allowsSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .detail, defaultContentTab: .comments))
        XCTAssertTrue(
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .comments, defaultContentTab: .comments,
                velocity: CGPoint(x: 360, y: 20)))
        XCTAssertFalse(
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .comments, defaultContentTab: .comments,
                velocity: CGPoint(x: -360, y: 20)))
        XCTAssertFalse(
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: true, selectedTab: .detail, defaultContentTab: .comments,
                velocity: CGPoint(x: 500, y: 0)))
        // Direction, clamping, commit thresholds, and continuous page geometry for `[.comments, .detail]`
        XCTAssertEqual(
            VideoDetailTabSwipeNavigationPolicy.targetTab(
                forSwipeFrom: .comments, defaultContentTab: .comments, velocity: CGPoint(x: -240, y: 30),
                translation: .zero), .detail)
        XCTAssertNil(
            VideoDetailTabSwipeNavigationPolicy.targetTab(
                forSwipeFrom: .comments, defaultContentTab: .comments, velocity: CGPoint(x: 240, y: 10),
                translation: .zero), "Rightward drag on comments must yield to global swipe-back")
        XCTAssertEqual(
            VideoDetailTabSwipeNavigationPolicy.targetTab(
                forSwipeFrom: .detail, defaultContentTab: .comments, velocity: CGPoint(x: 240, y: -20),
                translation: .zero), .comments)
        XCTAssertNil(
            VideoDetailTabSwipeNavigationPolicy.targetTab(
                forSwipeFrom: .detail, defaultContentTab: .comments, velocity: CGPoint(x: -240, y: 0),
                translation: .zero))
        XCTAssertEqual(
            VideoDetailTabSwipeNavigationPolicy.clampedDragOffset(
                for: 50, from: .comments, defaultContentTab: .comments, containerWidth: 400), 0)
        XCTAssertEqual(
            VideoDetailTabSwipeNavigationPolicy.clampedDragOffset(
                for: -500, from: .comments, defaultContentTab: .comments, containerWidth: 400), -400)
        XCTAssertEqual(
            VideoDetailTabSwipeNavigationPolicy.clampedDragOffset(
                for: -40, from: .detail, defaultContentTab: .comments, containerWidth: 400), 0)
        XCTAssertEqual(
            VideoDetailTabSwipeNavigationPolicy.clampedDragOffset(
                for: 520, from: .detail, defaultContentTab: .comments, containerWidth: 400), 400)
        XCTAssertTrue(
            VideoDetailTabSwipeNavigationPolicy.shouldCommitTabSwitch(
                from: .comments, defaultContentTab: .comments, translationX: -120, velocityX: -80, containerWidth: 400))
        XCTAssertFalse(
            VideoDetailTabSwipeNavigationPolicy.shouldCommitTabSwitch(
                from: .comments, defaultContentTab: .comments, translationX: -120, velocityX: 220, containerWidth: 400))
        XCTAssertTrue(
            VideoDetailTabSwipeNavigationPolicy.shouldCommitTabSwitch(
                from: .detail, defaultContentTab: .comments, translationX: 110, velocityX: 50, containerWidth: 400))
        // Driver slide transforms for `.comments -> .detail` (left swipe) and `.detail -> .comments` (right swipe)
        let driver = VideoDetailTabSwipeDriver()
        let detailSlide = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let detailScroll = UIScrollView(frame: detailSlide.bounds)
        let detailHosting = UIView(frame: detailSlide.bounds)
        let commentsSlide = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let commentsTable = UIScrollView(frame: commentsSlide.bounds)
        driver.registerDetailViews(
            slideView: detailSlide, scrollView: detailScroll, hostingView: detailHosting, isActive: false)
        driver.registerCommentsViews(slideView: commentsSlide, tableView: commentsTable, isActive: true)
        driver.beginInteractiveDrag(
            from: .comments, to: .detail, defaultContentTab: .comments, containerWidth: 400, targetScrollOffset: nil)
        XCTAssertEqual(commentsSlide.transform.tx, 0, accuracy: 0.001)
        XCTAssertEqual(detailSlide.transform.tx, 400, accuracy: 0.001)
        driver.updateInteractiveDrag(
            offset: -140, from: .comments, defaultContentTab: .comments, containerWidth: 400)
        XCTAssertEqual(commentsSlide.transform.tx, -140, accuracy: 0.001)
        XCTAssertEqual(detailSlide.transform.tx, 260, accuracy: 0.001)
        var committedTabs: [VideoDetailContentTab] = []
        driver.finishInteractiveDrag(
            shouldCommit: true, from: .comments, to: .detail, defaultContentTab: .comments, currentOffset: -140,
            velocityX: -620, containerWidth: 400
        ) { committedTabs.append(.detail) }
        driver.finalizeActiveAnimatorImmediatelyIfNeeded()
        XCTAssertEqual(committedTabs, [.detail])
        XCTAssertFalse(detailSlide.isHidden)
        XCTAssertTrue(commentsSlide.isHidden)
        driver.syncSteadyStateVisibility(selectedTab: .detail)
        driver.beginInteractiveDrag(
            from: .detail, to: .comments, defaultContentTab: .comments, containerWidth: 400, targetScrollOffset: nil)
        driver.updateInteractiveDrag(offset: 150, from: .detail, defaultContentTab: .comments, containerWidth: 400)
        XCTAssertEqual(detailSlide.transform.tx, 150, accuracy: 0.001)
        XCTAssertEqual(commentsSlide.transform.tx, -250, accuracy: 0.001)
        driver.finishInteractiveDrag(
            shouldCommit: true, from: .detail, to: .comments, defaultContentTab: .comments, currentOffset: 150,
            velocityX: 620, containerWidth: 400
        ) { committedTabs.append(.comments) }
        XCTAssertEqual(driver.effectiveSelectedTab(fallback: .detail), .comments)
        driver.finalizeActiveAnimatorImmediatelyIfNeeded()
        XCTAssertEqual(committedTabs, [.detail, .comments])
        XCTAssertTrue(detailSlide.isHidden)
        XCTAssertFalse(commentsSlide.isHidden)
        // Bridge + UINavigationController native global back gesture arbitration when default tab is `.comments`
        let dependencies = AppDependencies()
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(#"{"bvid":"BVDefaultCommentsBack1","title":"默认评论页右滑返回测试","dimension":{"width":1920,"height":1080}}"#.utf8))
        let viewModel = VideoDetailViewModel(
            seedVideo: video, api: dependencies.api, libraryStore: libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
        var selectedTab: VideoDetailContentTab = .comments
        let tabBinding = Binding<VideoDetailContentTab>(get: { selectedTab }, set: { selectedTab = $0 })
        let bridge = VideoDetailRotationBridgeViewController(
            initialVideo: video, viewModel: viewModel, runtimeSettings: runtime, dependencies: dependencies,
            openVideoOwnerRoute: nil, selectedContentTab: tabBinding, onShowNetworkDiagnostics: {},
            onShowFavoriteFolders: {}, onShowCoinPicker: {}, onOpenCommentComposer: { _ in }, onShowDanmakuSettings: {},
            onPresentPlayerMoreControls: { _, _ in }, onDismissPlayerMoreControls: {}, onReply: { _ in },
            onSystemChromeVisibilityChange: { _ in }, onNavigateBack: {})
        defer {
            bridge.prepareForDismantle()
            viewModel.stopPlaybackForNavigation()
        }
        let root = UIViewController()
        let navigationController = UINavigationController(rootViewController: root)
        navigationController.pushViewController(bridge, animated: false)
        bridge.loadViewIfNeeded()
        let contentPopGesture = try XCTUnwrap(navigationController.interactiveContentPopGestureRecognizer)
        let edgePopGesture = try XCTUnwrap(navigationController.interactivePopGestureRecognizer)
        let commentsVerticalScroll = UIScrollView(frame: CGRect(x: 0, y: 240, width: 400, height: 560))
        commentsVerticalScroll.contentSize = CGSize(width: 400, height: 1800)
        bridge.view.addSubview(commentsVerticalScroll)
        XCTAssertTrue(
            bridge.gestureRecognizerShouldBegin(contentPopGesture),
            "默认打开评论页时，评论页应允许触发 iOS 原生全局右滑返回")
        XCTAssertTrue(bridge.gestureRecognizerShouldBegin(edgePopGesture))
        XCTAssertTrue(
            bridge.gestureRecognizer(
                edgePopGesture, shouldBeRequiredToFailBy: commentsVerticalScroll.panGestureRecognizer))
        // After swiping left to `.detail`, system back must yield so right-swipe returns to `.comments`.
        selectedTab = .detail
        bridge.updateSelectedContentTab(tabBinding)
        XCTAssertFalse(bridge.gestureRecognizerShouldBegin(contentPopGesture))
        XCTAssertFalse(bridge.gestureRecognizerShouldBegin(edgePopGesture))
        XCTAssertFalse(
            bridge.gestureRecognizer(
                edgePopGesture, shouldBeRequiredToFailBy: commentsVerticalScroll.panGestureRecognizer))
        // Switching setting back to `.detail` updates runtimeSettings live.
        libraryStore.setVideoDetailDefaultContentTab(.detail)
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(runtime.defaultContentTab, .detail)
        XCTAssertTrue(bridge.gestureRecognizerShouldBegin(contentPopGesture))
    }
}
