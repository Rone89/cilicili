import Foundation
import XCTest
import UIKit

@testable import bili

final class FormalStartupFeatureTests: XCTestCase {
    @MainActor
    func testRetiredHomeToolbarPreferencesAreRemoved() {
        for enabled in [false, true] {
            let defaults = makeUserDefaults()
            let key = "cc.bili.home.avatarNavigationExperimentEnabled.v1"
            defaults.set(enabled, forKey: key)
            let pickerKey = "cc.bili.home.toolbarPickerStyle.v1"
            defaults.set("liquidGlass", forKey: pickerKey)
            let store = LibraryStore(userDefaults: defaults)
            XCTAssertNil(defaults.object(forKey: key))
            XCTAssertNil(defaults.object(forKey: pickerKey))
            XCTAssertEqual(store.visibleRootTabs, AppTab.defaultVisibleTabs)
        }
    }

    @MainActor
    func testVideoBottomEdgeBindingIsIdempotentAndRestoresScrollConfiguration() {
        let scroll = UIScrollView()
        scroll.contentInset = UIEdgeInsets(top: 100, left: 0, bottom: 80, right: 0)
        scroll.contentOffset = CGPoint(x: 0, y: 40)
        scroll.bottomEdgeEffect.style = .hard
        scroll.bottomEdgeEffect.isHidden = true
        let toolbar = UIToolbar()
        let binding = VideoDetailBottomEdgeEffectBinding()
        binding.update(scrollView: scroll, container: toolbar, enabled: false)
        XCTAssertTrue(toolbar.interactions.isEmpty)
        binding.update(scrollView: scroll, container: toolbar, enabled: true)
        binding.update(scrollView: scroll, container: toolbar, enabled: true)
        let interactions = toolbar.interactions.compactMap { $0 as? UIScrollEdgeElementContainerInteraction }
        XCTAssertEqual(interactions.count, 1)
        XCTAssertTrue(interactions.first?.scrollView === scroll)
        XCTAssertEqual(interactions.first?.edge, .bottom)
        XCTAssertEqual(scroll.bottomEdgeEffect.style, .soft)
        XCTAssertFalse(scroll.bottomEdgeEffect.isHidden)
        XCTAssertEqual(scroll.contentInset.bottom, 80)
        XCTAssertEqual(scroll.contentOffset.y, 40)
        binding.update(scrollView: scroll, container: toolbar, enabled: false)
        XCTAssertFalse(toolbar.interactions.contains { $0 is UIScrollEdgeElementContainerInteraction })
        XCTAssertEqual(scroll.bottomEdgeEffect.style, .hard)
        XCTAssertTrue(scroll.bottomEdgeEffect.isHidden)
    }

    @MainActor
    func testVideoBottomEdgeStyleSurvivesTabCrossfadeAndRespectsBlurDisable() {
        // Exercise either representable update order and rapid switches.
        for updatesIncomingFirst in [false, true] {
            let pages = [UIScrollView(), UIScrollView()]
            let bindings = [VideoDetailBottomEdgeEffectBinding(), VideoDetailBottomEdgeEffectBinding()]
            let toolbar = UIToolbar()
            for page in pages {
                page.bottomEdgeEffect.style = .hard
                page.bottomEdgeEffect.isHidden = true
            }
            for index in pages.indices {
                bindings[index].update(scrollView: pages[index], container: toolbar,
                                       enabled: true, isActiveContent: index == 0)
            }
            var outgoing = 0
            for _ in 0..<20 {
                let incoming = 1 - outgoing
                let order = updatesIncomingFirst ? [incoming, outgoing] : [outgoing, incoming]
                for index in order {
                    bindings[index].update(scrollView: pages[index], container: toolbar,
                                           enabled: true, isActiveContent: index == incoming)
                    // The outgoing page is still visible until its opacity animation ends.
                    XCTAssertEqual(pages[outgoing].bottomEdgeEffect.style, .soft)
                    XCTAssertEqual(pages[incoming].bottomEdgeEffect.style, .soft)
                }
                let interactions = toolbar.interactions.compactMap { $0 as? UIScrollEdgeElementContainerInteraction }
                XCTAssertEqual(interactions.count, 1)
                XCTAssertTrue(interactions.first?.scrollView === pages[incoming])
                outgoing = incoming
            }
            for index in pages.indices {
                bindings[index].update(scrollView: pages[index], container: toolbar, enabled: false)
                XCTAssertEqual(pages[index].bottomEdgeEffect.style, .hard)
                XCTAssertTrue(pages[index].bottomEdgeEffect.isHidden)
            }
            XCTAssertFalse(toolbar.interactions.contains { $0 is UIScrollEdgeElementContainerInteraction })
        }
    }

    @MainActor
    func testVideoBottomEdgeBindingMovesBetweenContainersAndReleasesOnDetach() {
        let scroll = UIScrollView()
        let first = UIView()
        let second = UIView()
        let binding = VideoDetailBottomEdgeEffectBinding()
        binding.update(scrollView: scroll, container: first, enabled: true)
        binding.update(scrollView: scroll, container: second, enabled: true)
        XCTAssertTrue(first.interactions.isEmpty)
        XCTAssertEqual(second.interactions.compactMap { $0 as? UIScrollEdgeElementContainerInteraction }.filter { $0.scrollView === scroll }.count, 1)
        binding.update(scrollView: scroll, container: nil, enabled: true)
        XCTAssertTrue(second.interactions.isEmpty)
    }

    @MainActor
    func testNestedSheetChromeOwnsBottomSoftEdgeEffectOnOuterScrollViewAcrossStates() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 440, height: 956)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        let vc = UIViewController()
        vc.toolbarItems = [
            UIBarButtonItem(title: "简介", style: .plain, target: nil, action: nil),
        ]
        let nav = UINavigationController(rootViewController: vc)
        nav.isToolbarHidden = false
        window.rootViewController = nav
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        let detailContainer = UIView(frame: window.bounds)
        let detailSlide = UIView()
        let detailInner = UIScrollView()
        detailSlide.addSubview(detailInner)
        vc.view.addSubview(detailContainer)

        let commentsContainer = UIView(frame: window.bounds)
        let commentsSlide = UIView()
        let commentsInner = UIScrollView()
        commentsSlide.addSubview(commentsInner)
        vc.view.addSubview(commentsContainer)

        let detailChrome = VideoDetailNestedSheetChrome()
        let commentsChrome = VideoDetailNestedSheetChrome()
        let driver = VideoDetailContentSheetDriver()
        detailChrome.install(in: detailContainer, wrapping: detailSlide, innerScrollView: detailInner)
        commentsChrome.install(in: commentsContainer, wrapping: commentsSlide, innerScrollView: commentsInner)
        detailChrome.attach(to: driver)
        commentsChrome.attach(to: driver)
        detailChrome.layoutDidChange(bounds: detailContainer.bounds)
        commentsChrome.layoutDidChange(bounds: commentsContainer.bounds)

        detailChrome.configureBottomEdgeEffect(enabled: true, isActiveContent: true)
        commentsChrome.configureBottomEdgeEffect(enabled: true, isActiveContent: false)
        window.layoutIfNeeded()

        let toolbar = try XCTUnwrap(nav.toolbar)
        let detailInteractions = toolbar.interactions
            .compactMap { $0 as? UIScrollEdgeElementContainerInteraction }
            .filter { $0.edge == .bottom }
        XCTAssertEqual(detailInteractions.count, 1)
        XCTAssertTrue(detailInteractions.first?.scrollView === detailChrome.outerScrollView)
        XCTAssertEqual(detailChrome.outerScrollView.bottomEdgeEffect.style, .soft)
        XCTAssertFalse(detailChrome.outerScrollView.bottomEdgeEffect.isHidden)
        XCTAssertEqual(commentsChrome.outerScrollView.bottomEdgeEffect.style, .soft)
        XCTAssertFalse(commentsChrome.outerScrollView.bottomEdgeEffect.isHidden)
        XCTAssertTrue(detailInner.bottomEdgeEffect.isHidden)
        XCTAssertTrue(commentsInner.bottomEdgeEffect.isHidden)

        // Switching active tab transfers toolbar bottom edge interaction to comments outerScrollView.
        detailChrome.configureBottomEdgeEffect(enabled: true, isActiveContent: false)
        commentsChrome.configureBottomEdgeEffect(enabled: true, isActiveContent: true)
        let commentsInteractions = toolbar.interactions
            .compactMap { $0 as? UIScrollEdgeElementContainerInteraction }
            .filter { $0.edge == .bottom }
        XCTAssertEqual(commentsInteractions.count, 1)
        XCTAssertTrue(commentsInteractions.first?.scrollView === commentsChrome.outerScrollView)

        // Disabling (fullscreen / inline overlay) detaches and hides cleanly.
        detailChrome.configureBottomEdgeEffect(enabled: false, isActiveContent: false)
        commentsChrome.configureBottomEdgeEffect(enabled: false, isActiveContent: true)
        XCTAssertTrue(
            toolbar.interactions
                .compactMap { $0 as? UIScrollEdgeElementContainerInteraction }
                .filter { $0.edge == .bottom }
                .isEmpty
        )
        XCTAssertTrue(commentsChrome.outerScrollView.bottomEdgeEffect.isHidden)

        detailChrome.detach()
        commentsChrome.detach()
    }

    @MainActor
    func testRetiredBottomBlurPreferenceIsRemovedWithoutChangingOtherSettings() {
        for oldValue in [false, true] {
            let defaults = makeUserDefaults()
            let key = "cc.bili.appearance.bottomScrollEdgeBlurExperimentEnabled.v1"
            defaults.set(oldValue, forKey: key)
            defaults.set(false, forKey: "cc.bili.appearance.followsSystemFontSize.v1")
            defaults.set("preserved", forKey: "unrelated.user.data")
            let store = LibraryStore(userDefaults: defaults)
            XCTAssertNil(defaults.object(forKey: key))
            XCTAssertFalse(store.followsSystemFontSize)
            XCTAssertEqual(defaults.string(forKey: "unrelated.user.data"), "preserved")
        }
    }

    @MainActor
    func testRetiredFixedVideoBottomBarPreferenceIsRemoved() {
        let defaults = makeUserDefaults()
        let key = "cc.bili.videoDetail.fixedBottomBarExperimentEnabled.v1"
        defaults.set(true, forKey: key)
        _ = LibraryStore(userDefaults: defaults)
        XCTAssertNil(defaults.object(forKey: key))
    }

    @MainActor
    func testLibraryStoreRemovesRetiredWarmupAndNetworkExperimentKeys() {
        let defaults = makeUserDefaults()
        let retiredKeys = [
            "cc.bili.home.feedWarmupExperimentEnabled.v1",
            "cc.bili.dynamic.feedWarmupExperimentEnabled.v1",
            "cc.bili.network.pathStabilizationExperimentEnabled.v1",
        ]
        retiredKeys.forEach { defaults.set(false, forKey: $0) }

        _ = LibraryStore(userDefaults: defaults)

        for key in retiredKeys {
            XCTAssertNil(defaults.object(forKey: key))
        }
    }

    func testHomeRecommendDiagnosticsCounterPolicyIncrementsRequestResponseAndFailureCounts() {
        let afterRequest = HomeRecommendDiagnosticsCounterPolicy.recordingRequest(previous: nil)
        XCTAssertEqual(afterRequest, ["request_count": 1])

        let afterSuccess = HomeRecommendDiagnosticsCounterPolicy.recordingResponse(
            previous: afterRequest,
            status: .succeeded
        )
        XCTAssertEqual(afterSuccess["request_count"], 1)
        XCTAssertEqual(afterSuccess["response_count"], 1)
        XCTAssertNil(afterSuccess["failure_count"])

        let afterFailure = HomeRecommendDiagnosticsCounterPolicy.recordingResponse(
            previous: afterSuccess,
            status: .failed
        )
        XCTAssertEqual(afterFailure["response_count"], 2)
        XCTAssertEqual(afterFailure["failure_count"], 1)
    }

    func testHomeRecommendDiagnosticsRequestPolicyRejectsStaleResponses() {
        let currentRequestID = UUID()

        XCTAssertTrue(
            HomeRecommendDiagnosticsRequestPolicy.acceptsResponse(
                currentRequestID: currentRequestID,
                responseRequestID: currentRequestID
            )
        )
        XCTAssertTrue(
            HomeRecommendDiagnosticsRequestPolicy.acceptsResponse(
                currentRequestID: currentRequestID,
                responseRequestID: nil
            )
        )
        XCTAssertFalse(
            HomeRecommendDiagnosticsRequestPolicy.acceptsResponse(
                currentRequestID: currentRequestID,
                responseRequestID: UUID()
            )
        )
    }

    func testLegacyHomeRecommendDiagnosticsSnapshotIgnoresRetiredExperimentState() throws {
        let legacyJSON = Data(
            """
            {
              "status": "idle",
              "source": "app",
              "endpoint": "",
              "profile": "",
              "authMode": "unknown",
              "isLoggedIn": false,
              "guestModeEnabled": false,
              "hasAccessKey": false,
              "hasSESSDATA": false,
              "hasDedeUserID": false,
              "hasBuvid": false,
              "hasBuvidFP": false,
              "identityKey": "",
              "experimentState": {
                "homeFeedWarmupEnabled": false,
                "dynamicFeedWarmupEnabled": false,
                "networkPathStabilizationEnabled": false,
                "sampleGroup": "control"
              }
            }
            """.utf8
        )

        let decoded = try JSONDecoder().decode(HomeRecommendDiagnosticsSnapshot.self, from: legacyJSON)

        XCTAssertEqual(decoded, .empty)
    }

    func testBaselineSnapshotKeepsFirstMarkersAndIncrementsNetworkCounters() {
        var snapshot = StageOneBaselineSnapshot(
            launchStartedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        snapshot.markHomeFirstInteractive(elapsedMilliseconds: 10)
        snapshot.markHomeFirstInteractive(elapsedMilliseconds: 20)
        snapshot.markHomeFirstData(elapsedMilliseconds: 30)
        snapshot.markHomeFirstData(elapsedMilliseconds: 40)
        snapshot.markDynamicFirstData(elapsedMilliseconds: 50)
        snapshot.markDynamicFirstData(elapsedMilliseconds: 60)
        snapshot.markStartupWarmupStarted(elapsedMilliseconds: 70)
        snapshot.markStartupWarmupStarted(elapsedMilliseconds: 80)
        snapshot.markStartupWarmupFinished(elapsedMilliseconds: 90)
        snapshot.markStartupWarmupFinished(elapsedMilliseconds: 100)
        snapshot.recordNetworkRawChange()
        snapshot.recordNetworkRawChange()
        snapshot.recordNetworkRefreshBatch()

        XCTAssertEqual(snapshot.homeFirstInteractiveMilliseconds, 10)
        XCTAssertEqual(snapshot.homeFirstDataMilliseconds, 30)
        XCTAssertEqual(snapshot.dynamicFirstDataMilliseconds, 50)
        XCTAssertEqual(snapshot.startupWarmupStartedMilliseconds, 70)
        XCTAssertEqual(snapshot.startupWarmupFinishedMilliseconds, 90)
        XCTAssertEqual(snapshot.networkRawChangeCount, 2)
        XCTAssertEqual(snapshot.networkRefreshBatchCount, 1)
    }

    func testBaselineHistoryUpsertsCurrentLaunchAndKeepsTwentySessions() {
        var history = StageOneBaselineHistory()

        for index in 0..<21 {
            history.upsert(
                StageOneBaselineSnapshot(
                    launchStartedAt: Date(timeIntervalSince1970: TimeInterval(index))
                )
            )
        }
        var updated = history.snapshots.last!
        updated.recordNetworkRawChange()
        history.upsert(updated)

        XCTAssertEqual(history.snapshots.count, 20)
        XCTAssertEqual(history.snapshots.first?.launchStartedAt, Date(timeIntervalSince1970: 1))
        XCTAssertEqual(history.snapshots.last?.networkRawChangeCount, 1)
    }

    func testNetworkSummaryCalculatesAveragesAndCoalescingRate() {
        var first = StageOneBaselineSnapshot(launchStartedAt: Date(timeIntervalSince1970: 1))
        var second = StageOneBaselineSnapshot(launchStartedAt: Date(timeIntervalSince1970: 2))
        for _ in 0..<4 { first.recordNetworkRawChange() }
        for _ in 0..<2 { first.recordNetworkRefreshBatch() }
        for _ in 0..<2 { second.recordNetworkRawChange() }
        second.recordNetworkRefreshBatch()

        let history = StageOneBaselineHistory(snapshots: [first, second])
        let summary = history.networkSummary()

        XCTAssertEqual(summary.sessionCount, 2)
        XCTAssertEqual(summary.rawChangeCount, 6)
        XCTAssertEqual(summary.refreshBatchCount, 3)
        XCTAssertEqual(summary.averageRawChangeCount, 3, accuracy: 0.001)
        XCTAssertEqual(summary.averageRefreshBatchCount, 1.5, accuracy: 0.001)
        XCTAssertEqual(summary.coalescingRatePercent, 50)
        XCTAssertEqual(
            history.networkSummary(excludingLaunchStartedAt: second.launchStartedAt).sessionCount,
            1
        )
    }

    func testLegacyBaselineSnapshotMapsDeferredWarmupFieldsAndIgnoresExperimentState() throws {
        let legacyJSON = Data(
            """
            {
              "launchStartedAt": 1,
              "experimentState": {
                "homeFeedWarmupEnabled": false,
                "dynamicFeedWarmupEnabled": true,
                "networkPathStabilizationEnabled": false,
                "sampleGroup": "home=off,dynamic=on,network=off"
              },
              "deferredWarmupStartedMilliseconds": 70,
              "deferredWarmupFinishedMilliseconds": 90,
              "networkRawChangeCount": 2,
              "networkRefreshBatchCount": 1
            }
            """.utf8
        )

        let snapshot = try JSONDecoder().decode(StageOneBaselineSnapshot.self, from: legacyJSON)

        XCTAssertEqual(snapshot.startupWarmupStartedMilliseconds, 70)
        XCTAssertEqual(snapshot.startupWarmupFinishedMilliseconds, 90)
        XCTAssertEqual(snapshot.networkRawChangeCount, 2)
        XCTAssertEqual(snapshot.networkRefreshBatchCount, 1)
    }

    @MainActor
    func testPlaybackNetworkRefreshCoordinatorAlwaysCoalescesRapidChanges() async {
        let coordinator = PlaybackNetworkRefreshCoordinator(stabilizationDelay: .milliseconds(20))
        var refreshCount = 0

        for _ in 0..<3 {
            coordinator.submit {
                refreshCount += 1
            }
        }

        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(refreshCount, 1)
    }

    private func makeUserDefaults() -> UserDefaults {
        let suiteName = "cc.bili.tests.formal-startup.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
        return defaults
    }
}
