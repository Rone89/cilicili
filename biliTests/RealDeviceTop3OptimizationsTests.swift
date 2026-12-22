import Foundation
import XCTest

@testable import bili

final class RealDeviceTop3OptimizationsTests: XCTestCase {
    // MARK: - Top 1: BVID 严格提取、av2bv 转换、PlayURL 查询参数与 WebpageHedge 唤醒门控
    func testStrictBVIDExtractionRejectsAppRecommendTrackingTokens() {
        let bogusURIs = [
            "bilibili://video/117668514367970?track_id=abc_BVeE_123",
            "bilibili://video/117668514367970?spmid=x.BVibf.0", "bilibili://video/117668514367970?track_id=BVrLSjn",
            "bilibili://video/117668514367970?track_id=BVpKPFIXisPp",
            "bilibili://video/117668514367970?track_id=BVTbgZFcvly",
            "bilibili://video/117668514367970?track_id=BVbusbtlTEd",
            "bilibili://video/117668514367970?track_id=BVwHRxoxuD",
            "bilibili://video/117668514367970?track_id=BVMqMclbA",
            "bilibili://video/117668514367970?track_id=BVdBIryfGZ",
        ]
        for uri in bogusURIs {
            XCTAssertNil(
                BiliVideoID.extractBVID(from: uri),
                "Tracking token inside URI must not be misidentified as BVID: \(uri)")
        }
        XCTAssertEqual(BiliVideoID.extractBVID(from: "https://www.bilibili.com/video/BV157ydz5ELt?p=1"), "BV157ydz5ELt")
        XCTAssertEqual(BiliVideoID.extractBVID(from: "bilibili://video/BV1Ygy7zvEBj?from=app"), "BV1Ygy7zvEBj")
    }
    func testAvToBVMatchesRealDevicePairs() {
        XCTAssertEqual(BiliVideoID.avToBV(117_668_514_367_970), "BV157ydz5ELt")
        XCTAssertEqual(BiliVideoID.avToBV(117_660_662_696_601), "BV1Ygy7zvEBj")
        XCTAssertEqual(BiliVideoID.avToBV(117_669_856_675_918), "BV1EhyozsEkA")
        XCTAssertEqual(BiliVideoID.avToBV(117_603_989_200_873), "BV1oYWo6JEZm")
        XCTAssertNil(BiliVideoID.avToBV(0))
        XCTAssertNil(BiliVideoID.avToBV(-1))
    }
    func testRecommendFeedItemConvertsAidToCanonicalBVIDEvenWithBogusBVInURI() throws {
        let json = """
            {
              "param": "117668514367970",
              "goto": "av",
              "card_goto": "av",
              "title": "真机复现推荐卡",
              "uri": "bilibili://video/117668514367970?track_id=foo_BVibf_bar&spmid=BVeE"
            }
            """
        let decoded = try JSONDecoder.bili.decode(RecommendFeedItem.self, from: Data(json.utf8))
        let item = try XCTUnwrap(decoded.asVideoItem())
        XCTAssertEqual(item.bvid, "BV157ydz5ELt")
        XCTAssertEqual(item.aid, 117_668_514_367_970)
    }
    func testPlayURLQueriesNeverSendSyntheticAVIDAsBVID() {
        let piliQuery = BiliAPIClient.piliPlusStylePlayURLQuery(
            bvid: "av117668514367970", cid: 43_549_525_172, qn: 64, tryLook: false)
        XCTAssertEqual(piliQuery["bvid"], "BV157ydz5ELt")
        XCTAssertNil(piliQuery["avid"])
        let standardQuery = BiliAPIClient.playURLQuery(
            bvid: "av117669856675918", cid: 43_549_525_172, qn: 64, streamSource: .web)
        XCTAssertEqual(standardQuery["bvid"], "BV1EhyozsEkA")
    }
    func testWebpageHedgeDelayGateWakesImmediatelyOnTriggerAndCancelsBeforeStart() async throws {
        let gate = PiliPlusWebpageHedgeDelayGate()
        let start = CFAbsoluteTimeGetCurrent()
        let waitTask = Task { try await gate.wait(nanoseconds: 2_000_000_000) }
        try await Task.sleep(nanoseconds: 25_000_000)
        await gate.trigger()
        try await waitTask.value
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000
        XCTAssertLessThan(elapsedMs, 300, "trigger() must wake delayed hedge immediately without waiting full delay")
        let cancelGate = PiliPlusWebpageHedgeDelayGate()
        let cancelTask = Task { try await cancelGate.wait(nanoseconds: 2_000_000_000) }
        try await Task.sleep(nanoseconds: 20_000_000)
        cancelTask.cancel()
        do {
            try await cancelTask.value
            XCTFail("Expected CancellationError when cancelled before delay expires")
        } catch is CancellationError {
            // Expected
        }
    }
    // MARK: - Top 2: 蜂窝 sidx 220ms 阶梯 fastFallback 与 pending 超时救援
    func testBootstrapFetchPolicyEnablesStaggeredFastFallbackOnNormalCellular() {
        let normalCellular = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let cellularPolicy = HLSRemoteByteRangeRequestPolicy.bootstrapFetchPolicy(
            urlCount: 3, environment: normalCellular)
        XCTAssertTrue(cellularPolicy.fetchStrategy.isFastFallback)
        XCTAssertEqual(cellularPolicy.remoteRequestPolicy.firstFallbackDelayNanoseconds, 130_000_000)
        XCTAssertEqual(cellularPolicy.remoteRequestPolicy.additionalFallbackDelayNanoseconds, 120_000_000)
        XCTAssertEqual(cellularPolicy.remoteRequestPolicy.smallRangeTimeout, 2.8, accuracy: 0.001)
        XCTAssertEqual(cellularPolicy.remoteRequestPolicy.largeRangeTimeout, 4.0, accuracy: 0.001)
        XCTAssertEqual(cellularPolicy.remoteRequestPolicy.attempts, 1)
        let singleURLCellular = HLSRemoteByteRangeRequestPolicy.cellularStartupIndex(urlCount: 1)
        XCTAssertEqual(singleURLCellular.attempts, 2)
        XCTAssertEqual(singleURLCellular.smallRangeTimeout, 2.8, accuracy: 0.001)
        XCTAssertEqual(singleURLCellular.largeRangeTimeout, 4.0, accuracy: 0.001)
        let wifi = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
        let wifiPolicy = HLSRemoteByteRangeRequestPolicy.bootstrapFetchPolicy(urlCount: 3, environment: wifi)
        XCTAssertTrue(wifiPolicy.fetchStrategy.isFastFallback)
        XCTAssertEqual(wifiPolicy.remoteRequestPolicy.firstFallbackDelayNanoseconds, 18_000_000)
        XCTAssertEqual(wifiPolicy.remoteRequestPolicy.smallRangeTimeout, 2.0, accuracy: 0.001)
        XCTAssertEqual(wifiPolicy.remoteRequestPolicy.largeRangeTimeout, 3.0, accuracy: 0.001)
        let lowPowerCellular = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: true, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let constrainedPolicy = HLSRemoteByteRangeRequestPolicy.bootstrapFetchPolicy(
            urlCount: 3, environment: lowPowerCellular)
        XCTAssertFalse(constrainedPolicy.fetchStrategy.isFastFallback)
        XCTAssertEqual(constrainedPolicy.remoteRequestPolicy.smallRangeTimeout, 2.8, accuracy: 0.001)
        let lowDataMode = PlaybackEnvironment(
            networkClass: .constrained, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let lowDataPolicy = HLSRemoteByteRangeRequestPolicy.bootstrapFetchPolicy(urlCount: 3, environment: lowDataMode)
        XCTAssertFalse(lowDataPolicy.fetchStrategy.isFastFallback)
        XCTAssertEqual(lowDataPolicy.remoteRequestPolicy.smallRangeTimeout, 2.8, accuracy: 0.001)
    }
    func testPendingWaiterTimeoutAndRaceReturnPromptlyWithoutBlockingOnSlowExistingTask() async throws {
        let slowForTimeout = Task<String, Error> {
            try await Task.sleep(nanoseconds: 3_000_000_000)
            return "too-late"
        }
        defer { slowForTimeout.cancel() }
        let timeoutStart = CFAbsoluteTimeGetCurrent()
        do {
            _ = try await HLSCachePendingWaiter.value(of: slowForTimeout, timeout: 40_000_000)
            XCTFail("Expected Timeout.timedOut")
        } catch HLSCachePendingWaiter.Timeout.timedOut {
            let timeoutElapsedMs = (CFAbsoluteTimeGetCurrent() - timeoutStart) * 1000
            XCTAssertLessThan(timeoutElapsedMs, 400, "Timeout must detach promptly without waiting for 3s task")
        }
        let slowExisting = Task<String, Error> {
            try await Task.sleep(nanoseconds: 3_000_000_000)
            return "slow"
        }
        defer { slowExisting.cancel() }
        let fastRescue = Task<String, Error> {
            try await Task.sleep(nanoseconds: 25_000_000)
            return "rescued"
        }
        let raceStart = CFAbsoluteTimeGetCurrent()
        let outcome = try await HLSCachePendingWaiter.race(existing: slowExisting, rescue: fastRescue)
        let raceElapsedMs = (CFAbsoluteTimeGetCurrent() - raceStart) * 1000
        XCTAssertEqual(outcome.value, "rescued")
        XCTAssertTrue(outcome.rescued)
        XCTAssertLessThan(raceElapsedMs, 400, "Race must return immediately when rescue wins")
    }
    // MARK: - Top 3: 播放器退出竞态、Holder 释放兜底与相关视频多层压栈上限
    @MainActor func testFinishTransitionRunningBeforeOnDisappearStillStopsPlayer() {
        RelatedVideoSuspendedPlaybackRegistry.shared.reset()
        let (detailVM, engine, _) = makeDetailViewModel(bvid: "BV157ydz5ELt")
        detailVM.libraryStore.setAutoPictureInPictureOnExitEnabled(false)
        // 模拟 transitionCoordinator completion 早于 SwiftUI .onDisappear 触发
        detailVM.markExitingVideoDetailRoute()
        detailVM.finishPlaybackStopAfterNavigationTransition()
        detailVM.stopPlaybackForNavigation()
        XCTAssertEqual(engine.stopCallCount, 1)
        XCTAssertNil(detailVM.stablePlayerViewModel)
    }
    @MainActor func testHolderCleanupStopsAlreadyInvalidatedPlayer() async {
        RelatedVideoSuspendedPlaybackRegistry.shared.reset()
        let (detailVM, engine, player) = makeDetailViewModel(bvid: "BV1Ygy7zvEBj")
        detailVM.libraryStore.setAutoPictureInPictureOnExitEnabled(false)
        // 模拟 .onDisappear 已将页面置为 invalidated 但漏调 finishPlaybackStopAfterNavigationTransition
        detailVM.stopPlaybackForNavigation()
        XCTAssertEqual(engine.stopCallCount, 0)
        let cleanup = VideoDetailViewModelHolderCleanupActions(viewModel: detailVM).makeCleanupPlayback()
        cleanup()
        try? await Task.sleep(nanoseconds: 50_000_000)
        withExtendedLifetime(player) {
            XCTAssertEqual(engine.stopCallCount, 1)
            XCTAssertFalse(engine.hasMedia)
            XCTAssertNil(detailVM.stablePlayerViewModel)
        }
    }
    @MainActor func testDeepRelatedVideoStackEvictsOlderSuspendedPlayerKeepingAtMostOne() {
        RelatedVideoSuspendedPlaybackRegistry.shared.reset()
        defer { RelatedVideoSuspendedPlaybackRegistry.shared.reset() }
        let (vmA, engineA, _) = makeDetailViewModel(bvid: "BV157ydz5ELt")
        let (vmB, engineB, _) = makeDetailViewModel(bvid: "BV1Ygy7zvEBj")
        defer {
            vmA.stopPlaybackForDeallocation()
            vmB.stopPlaybackForDeallocation()
        }
        // A -> B：保留 A 挂起，仅暂停不销毁，确保 1 层返回秒续播
        vmA.markRelatedVideoNavigation()
        vmA.stopPlaybackForNavigation()
        XCTAssertEqual(engineA.pauseCallCount, 1)
        XCTAssertEqual(engineA.stopCallCount, 0)
        XCTAssertNotNil(vmA.stablePlayerViewModel)
        // B -> C：保留 B 挂起，自动驱逐更深层的 A，避免栈内堆叠多套 AVPlayer/LocalHLSProxyServer
        vmB.markRelatedVideoNavigation()
        vmB.stopPlaybackForNavigation()
        XCTAssertEqual(engineB.pauseCallCount, 1)
        XCTAssertEqual(engineB.stopCallCount, 0)
        XCTAssertNotNil(vmB.stablePlayerViewModel)
        XCTAssertEqual(engineA.stopCallCount, 1)
        XCTAssertNil(vmA.stablePlayerViewModel)
    }
    @MainActor private func makeDetailViewModel(bvid: String) -> (
        VideoDetailViewModel, PlayerLifecycleEngineSpy, PlayerStateViewModel
    ) {
        let suiteName = "Top3OptimizationsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }
        let sessionStore = SessionStore(
            keychain: KeychainStore.inMemory(service: "cc.bili.tests.top3.\(UUID().uuidString)"))
        let libraryStore = LibraryStore(userDefaults: defaults)
        let api = BiliAPIClient(
            session: URLSession(configuration: .ephemeral), sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared)
        let seed = VideoItem(
            bvid: bvid, aid: 117_668_514_367_970, title: "测试视频 \(bvid)", pic: nil, desc: nil, duration: 300,
            pubdate: nil, owner: nil, stat: nil, cid: 43_549_525_172, pages: nil, dimension: nil)
        let detailVM = VideoDetailViewModel(
            seedVideo: seed, api: api, libraryStore: libraryStore, sessionStore: sessionStore,
            sponsorBlockService: SponsorBlockService(session: URLSession(configuration: .ephemeral)))
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        let player = PlayerStateViewModel(
            videoURL: URL(string: "https://example.com/\(bvid).m4s"), audioURL: nil, title: seed.title,
            referer: "https://www.bilibili.com/video/\(bvid)", engine: engine)
        detailVM.stablePlayerViewModel = player
        return (detailVM, engine, player)
    }
}
