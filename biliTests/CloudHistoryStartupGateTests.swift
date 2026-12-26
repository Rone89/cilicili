import XCTest

@testable import bili

/// 启动链路云端历史门控回归：无本地历史时，url 阶段不得被 /x/v2/history
/// 的完整耗时阻塞；预算内拿到按原语义恢复，晚到则走延迟校正。
@MainActor final class CloudHistoryStartupGateTests: XCTestCase {
    func testSlowCloudHistoryDoesNotBlockStartupGate() async throws {
        let aid = Int.random(in: 1_000_000...9_000_000)
        let cid = Int.random(in: 100_000...999_999)
        let dependencies = AppDependencies()
        let vm = try makeDetailVM(dependencies: dependencies, aid: aid, cid: cid)
        let history = try makeHistory(progress: 500, cid: cid)
        await VideoPreloadCenter.shared.prefetchCloudHistoryProgress(aid: aid) {
            try? await Task.sleep(nanoseconds: 800_000_000)
            return history
        }
        let data = emptyPlayURLData()
        let start = CACurrentMediaTime()
        let redirected = await vm.prepareHistoryResumeBeforeApplyingPlayURL(data, cid: cid)
        let elapsed = CACurrentMediaTime() - start
        XCTAssertFalse(redirected)
        XCTAssertLessThan(
            elapsed, 0.5, "Startup gate must time-box the cloud history wait instead of blocking on the full request.")
        XCTAssertNil(vm.pendingPlaybackHistoryResumeTime)
        // 晚到的历史仍要生效：播放器未创建时写入待恢复路径。
        let deadline = ContinuousClock.now + .seconds(2)
        while vm.pendingPlaybackHistoryResumeTime == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(vm.pendingPlaybackHistoryResumeTime, 500)
        XCTAssertEqual(vm.pendingPlaybackHistoryResumeCID, cid)
    }
    func testFastCloudHistoryResumesWithinGate() async throws {
        let aid = Int.random(in: 1_000_000...9_000_000)
        let cid = Int.random(in: 100_000...999_999)
        let dependencies = AppDependencies()
        let vm = try makeDetailVM(dependencies: dependencies, aid: aid, cid: cid)
        let history = try makeHistory(progress: 300, cid: cid)
        await VideoPreloadCenter.shared.prefetchCloudHistoryProgress(aid: aid) {
            try? await Task.sleep(nanoseconds: 10_000_000)
            return history
        }
        let start = CACurrentMediaTime()
        let redirected = await vm.prepareHistoryResumeBeforeApplyingPlayURL(emptyPlayURLData(), cid: cid)
        let elapsed = CACurrentMediaTime() - start
        XCTAssertFalse(redirected)
        XCTAssertLessThan(elapsed, 0.5, "A fast history response must never stretch the startup gate.")
        // 门控的核心性质是"不阻塞 + 恢复最终生效"。快历史通常在门内写入
        // pending，主线程拥塞时可能走晚到校正路径，两者都必须在短时间内生效。
        let deadline = ContinuousClock.now + .seconds(2)
        while vm.pendingPlaybackHistoryResumeTime == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(vm.pendingPlaybackHistoryResumeTime, 300)
        XCTAssertEqual(vm.pendingPlaybackHistoryResumeCID, cid)
    }
    func testSharedHistoryPrefetchDedupsAndCaches() async throws {
        let aid = Int.random(in: 1_000_000...9_000_000)
        let cid = Int.random(in: 100_000...999_999)
        let history = try makeHistory(progress: 120, cid: cid)
        let counter = FetchCounter()
        await VideoPreloadCenter.shared.prefetchCloudHistoryProgress(aid: aid) {
            await counter.bump()
            try? await Task.sleep(nanoseconds: 50_000_000)
            return history
        }
        // 第二次预取必须加入同一任务，而不是再发一次请求。
        await VideoPreloadCenter.shared.prefetchCloudHistoryProgress(aid: aid) {
            await counter.bump()
            return nil
        }
        let first = await VideoPreloadCenter.shared.cloudHistoryProgress(for: aid) {
            await counter.bump()
            return nil
        }
        XCTAssertEqual(first?.progress, 120)
        // 命中短 TTL 缓存：即使注入失败闭包也不得再请求。
        let second = await VideoPreloadCenter.shared.cloudHistoryProgress(for: aid) {
            await counter.bump()
            return nil
        }
        XCTAssertEqual(second?.progress, 120)
        let count = await counter.value
        XCTAssertEqual(count, 1)
    }
    func testLocalHistoryDecisionMatchesAcrossBothStartupPaths() async throws {
        let data = PlayURLData(
            code: 0, message: nil, durl: [], dash: nil, quality: 80, acceptQuality: [80], acceptDescription: nil,
            supportFormats: [], lastPlayTime: nil, lastPlayCID: 102)
        for manual in [false, true] {
            let sync = try makeMultiPageVM()
            let asyncVM = try makeMultiPageVM()
            if manual {
                sync.manuallySelectedPageCID = 101
                asyncVM.manuallySelectedPageCID = 101
            }
            let immediate = sync.prepareHistoryResumeSynchronouslyIfPossible(data, cid: 101)
            let deferred = await asyncVM.prepareHistoryResumeBeforeApplyingPlayURL(data, cid: 101)
            XCTAssertEqual(immediate, !manual)
            XCTAssertEqual(deferred, !manual)
            XCTAssertEqual(sync.selectedCID, manual ? 101 : 102)
            XCTAssertEqual(asyncVM.selectedCID, sync.selectedCID)
            XCTAssertNil(sync.cloudHistoryResumeTask)
            XCTAssertNil(asyncVM.cloudHistoryResumeTask)
        }
    }

    func testManualPageSwitchIsNotAHistoryRedirect() async throws {
        let vm = try makeMultiPageVM()
        let cid = try XCTUnwrap(vm.selectedCID)
        let release = try installPausedHistory(vm, target: cid)
        defer { release.finish() }
        let result = Task { await vm.prepareHistoryResumeBeforeApplyingPlayURL(emptyPlayURLData(), cid: cid) }
        try await waitForHistoryGate(vm)
        vm.manuallySelectedPageCID = cid + 1
        vm.selectedCID = cid + 1
        release.finish()
        let redirected = await result.value
        XCTAssertFalse(redirected)
        XCTAssertEqual(vm.selectedCID, cid + 1)
        XCTAssertNil(vm.pendingPlaybackHistoryResumeTime)
    }

    func testCloudHistoryCanStillRedirectToAnotherPage() async throws {
        let vm = try makeMultiPageVM()
        let cid = try XCTUnwrap(vm.selectedCID)
        let release = try installPausedHistory(vm, target: cid + 1)
        release.finish()
        let redirected = await vm.prepareHistoryResumeBeforeApplyingPlayURL(emptyPlayURLData(), cid: cid)
        XCTAssertTrue(redirected)
        XCTAssertEqual(vm.selectedCID, cid + 1)
        XCTAssertEqual(vm.consumePendingPlaybackHistoryResumeTime(for: cid + 1), 300)
        XCTAssertNil(vm.consumePendingPlaybackHistoryResumeTime(for: cid + 1))
    }

    func testReplacedOrCancelledApplicationCannotPublishAfterHistoryWait() async throws {
        enum Change: CaseIterable { case retry, leave, cancel }
        for change in Change.allCases {
            let vm = try makeMultiPageVM()
            let cid = try XCTUnwrap(vm.selectedCID)
            let release = try installPausedHistory(vm, target: cid)
            defer { release.finish() }
            let old = Task { await vm.applyPlayURLData(emptyPlayURLData(), cid: cid, page: nil, source: "old") }
            try await waitForHistoryGate(vm)
            switch change {
            case .retry:
                await vm.applyWebPageFastStartPlayURLData(emptyPlayURLData(), cid: cid)
                XCTAssertEqual(vm.lastPlayURLSource, "webpageFastStart")
            case .leave: vm.isPlaybackInvalidatedForNavigation = true
            case .cancel: old.cancel()
            }
            let expectedState = vm.playURLState
            release.finish()
            await old.value
            XCTAssertEqual(vm.lastPlayURLSource, change == .retry ? "webpageFastStart" : nil)
            XCTAssertEqual(vm.playURLState, expectedState)
            XCTAssertNil(vm.pendingPlaybackHistoryResumeTime)
            XCTAssertNil(vm.stablePlayerViewModel)
        }
    }

    private func makeMultiPageVM() throws -> VideoDetailViewModel {
        let aid = Int.random(in: 10_000_000...99_999_999)
        let json = """
            {"bvid":"BVGate\(aid)","title":"Gate","cid":101,"aid":\(aid),
             "pages":[{"cid":101,"page":1},{"cid":102,"page":2}]}
            """
        let video = try JSONDecoder.bili.decode(VideoItem.self, from: Data(json.utf8))
        let dependencies = AppDependencies()
        return VideoDetailViewModel(
            seedVideo: video, api: dependencies.api, libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
    }

    private func installPausedHistory(_ vm: VideoDetailViewModel, target: Int) throws -> AsyncStream<Void>.Continuation {
        let (stream, release) = AsyncStream<Void>.makeStream()
        let history = try makeHistory(progress: 300, cid: target)
        vm.cloudHistoryResumeTaskAid = vm.detail.aid
        vm.cloudHistoryResumeTask = Task {
            for await _ in stream {}
            return history
        }
        return release
    }

    private func waitForHistoryGate(_ vm: VideoDetailViewModel) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !vm.didResolveCloudHistoryResume && ContinuousClock.now < deadline { await Task.yield() }
        XCTAssertTrue(vm.didResolveCloudHistoryResume)
        XCTAssertNotNil(vm.cloudHistoryResumeTask)
    }
    private func makeDetailVM(dependencies: AppDependencies, aid: Int, cid: Int) throws -> VideoDetailViewModel {
        let json = """
            {"bvid":"BV1Gate\(aid)","title":"Cloud history gate probe","cid":\(cid),"aid":\(aid)}
            """
        let video = try JSONDecoder.bili.decode(VideoItem.self, from: Data(json.utf8))
        return VideoDetailViewModel(
            seedVideo: video, api: dependencies.api, libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
    }
    private func makeHistory(progress: Double, cid: Int) throws -> VideoHistoryProgress {
        let json = #"{"progress":\#(progress),"last_play_cid":\#(cid)}"#
        return try JSONDecoder().decode(VideoHistoryProgress.self, from: Data(json.utf8))
    }
    private func emptyPlayURLData() -> PlayURLData {
        PlayURLData(
            code: 0, message: nil, durl: [], dash: nil, quality: 80, acceptQuality: [80, 32], acceptDescription: nil,
            supportFormats: [], lastPlayTime: nil, lastPlayCID: nil)
    }
}

private actor FetchCounter {
    private(set) var value = 0
    func bump() { value += 1 }
}
