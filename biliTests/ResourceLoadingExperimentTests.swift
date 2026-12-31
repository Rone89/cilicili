import Combine
import XCTest

@testable import bili

final class ResourceLoadingExperimentTests: XCTestCase {
    func testResumePacketWarmupBudgetIsAlwaysApplied() {
        XCTAssertEqual(ResourceLoadingExperiment.resumeWarmupWait(normalBudget: 0.12), 0.22, accuracy: 0.001)
        XCTAssertEqual(ResourceLoadingExperiment.resumeWarmupWait(normalBudget: 0.18), 0.28, accuracy: 0.001)
    }
    func testReadRequestCoalescerSharesOneConcurrentOperation() async throws {
        let coalescer = BiliReadRequestCoalescer()
        let counter = RequestCounter()
        let request: @Sendable () async throws -> Data = {
            try await coalescer.data(for: "same-read") {
                await counter.increment()
                try await Task.sleep(nanoseconds: 40_000_000)
                return Data("shared".utf8)
            }
        }
        async let first: Data = request()
        async let second: Data = request()
        let values = try await (first, second)
        let requestCount = await counter.value
        XCTAssertEqual(values.0, Data("shared".utf8))
        XCTAssertEqual(values.1, Data("shared".utf8))
        XCTAssertEqual(requestCount, 1)
    }
    func testWBICanonicalCacheAndCoalescingKeysIgnoreSignatureAndTimeout() throws {
        var first = URLRequest(
            url: try XCTUnwrap(
                URL(string: "https://api.bilibili.com/x/space/wbi/acc/info?mid=12345&wts=1700000001&w_rid=aaa111")))
        first.timeoutInterval = 8
        first.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        var second = URLRequest(
            url: try XCTUnwrap(
                URL(string: "https://api.bilibili.com/x/space/wbi/acc/info?w_rid=bbb222&wts=1700000099&mid=12345")))
        second.timeoutInterval = 20
        second.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        var differentUser = URLRequest(
            url: try XCTUnwrap(
                URL(string: "https://api.bilibili.com/x/space/wbi/acc/info?mid=99999&wts=1700000001&w_rid=aaa111")))
        differentUser.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        XCTAssertEqual(BiliAPIClient.responseCacheKey(for: first), BiliAPIClient.responseCacheKey(for: second))
        XCTAssertEqual(
            BiliAPIClient.readRequestCoalescingKey(for: first), BiliAPIClient.readRequestCoalescingKey(for: second))
        XCTAssertNotEqual(
            BiliAPIClient.responseCacheKey(for: first), BiliAPIClient.responseCacheKey(for: differentUser))
        XCTAssertNotEqual(
            BiliAPIClient.readRequestCoalescingKey(for: first),
            BiliAPIClient.readRequestCoalescingKey(for: differentUser))
    }
    func testReadRequestCoalescerPromotesDemotesAndCancelsWhenLastWaiterCancels() async throws {
        let coalescer = BiliReadRequestCoalescer()
        let probe = CoalescerProbe()
        let lowTask = Task<Data, Error> {
            try await coalescer.data(for: "cancel-and-priority", priority: URLSessionTask.lowPriority) { handle in
                await probe.recordStart(handle: handle)
                do {
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                    return Data("done".utf8)
                } catch is CancellationError {
                    await probe.markCancelled()
                    throw CancellationError()
                }
            }
        }
        let started = await eventually { await probe.started }
        XCTAssertTrue(started)
        let initialPriority = await probe.currentPriority()
        XCTAssertEqual(initialPriority ?? -1, URLSessionTask.lowPriority, accuracy: 0.01)
        let highTask = Task<Data, Error> {
            try await coalescer.data(for: "cancel-and-priority", priority: URLSessionTask.highPriority) { _ in
                XCTFail("High priority waiter should coalesce into the in-flight request")
                return Data()
            }
        }
        let promoted = await eventually {
            guard let p = await probe.currentPriority() else { return false }
            return abs(p - URLSessionTask.highPriority) < 0.01
        }
        XCTAssertTrue(promoted)
        // Cancelling only the high-priority waiter must NOT cancel the underlying request,
        // and should demote priority back to the remaining low-priority waiter.
        highTask.cancel()
        _ = await highTask.result
        let demoted = await eventually {
            guard let p = await probe.currentPriority() else { return false }
            return abs(p - URLSessionTask.lowPriority) < 0.01
        }
        XCTAssertTrue(demoted)
        let cancelledAfterFirst = await probe.cancelled
        XCTAssertFalse(cancelledAfterFirst)
        // Cancelling the final remaining waiter must cancel the underlying operation.
        lowTask.cancel()
        _ = await lowTask.result
        let cancelledAfterLast = await eventually { await probe.cancelled }
        XCTAssertTrue(cancelledAfterLast)
    }
    func testReadRequestCoalescerKeepsHighestRemainingWaiterAfterMiddleCancels() async {
        let coalescer = BiliReadRequestCoalescer()
        let probe = CoalescerProbe()
        func join(_ priority: Float) -> Task<Data, Error> {
            Task {
                try await coalescer.data(for: "three-priorities", priority: priority) { handle in
                    await probe.recordStart(handle: handle)
                    try await Task.sleep(for: .seconds(5))
                    return Data()
                }
            }
        }
        let low = join(URLSessionTask.lowPriority)
        let started = await eventually { await probe.started }
        XCTAssertTrue(started)
        let middle = join(URLSessionTask.defaultPriority)
        let raised = await eventually { await probe.currentPriority() == URLSessionTask.defaultPriority }
        XCTAssertTrue(raised)
        let high = join(URLSessionTask.highPriority)
        let highest = await eventually { await probe.currentPriority() == URLSessionTask.highPriority }
        XCTAssertTrue(highest)
        middle.cancel()
        _ = await middle.result
        let afterMiddle = await probe.currentPriority()
        XCTAssertEqual(afterMiddle, URLSessionTask.highPriority)
        high.cancel()
        _ = await high.result
        let afterHigh = await probe.currentPriority()
        XCTAssertEqual(afterHigh, URLSessionTask.lowPriority)
        low.cancel()
        _ = await low.result
    }

    func testURLSessionFactoryCompressionHeadersAndSharedMediaDownloadSession() {
        let apiHeaders = BiliURLSessionFactory.apiHeaders(
            referer: "https://www.bilibili.com", userAgent: nil, cookieHeader: "")
        XCTAssertEqual(apiHeaders["Accept-Encoding"], "zstd, br, gzip, deflate")
        XCTAssertNil(BiliURLSessionFactory.imageHeaders()["Accept-Encoding"])
        XCTAssertNil(
            BiliURLSessionFactory.playbackHeaders(referer: "https://www.bilibili.com/", cookieHeader: nil)[
                "Accept-Encoding"])
        XCTAssertTrue(
            BiliURLSessionFactory.sharedMediaDownloadSession === BiliURLSessionFactory.sharedMediaDownloadSession)
    }
    private func eventually(timeout: Duration = .seconds(2), condition: @escaping @Sendable () async -> Bool) async
        -> Bool
    {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await condition()
    }
    func testDiagnosticsSummarizeEventsWithoutRequestIdentity() {
        let diagnostics = ResourceLoadingDiagnostics(maximumEventCount: 2, shouldRecord: { true })
        diagnostics.record(.firstScreenWindow, durationMilliseconds: 950)
        diagnostics.record(.backgroundPreloadDeferred, durationMilliseconds: 700)
        diagnostics.record(.readRequestOwner, durationMilliseconds: 120)
        diagnostics.record(.readRequestShared, durationMilliseconds: 90)
        diagnostics.record(.dynamicSnapshotSaved, value: 4_096)
        diagnostics.record(.resumeWarmupHit, durationMilliseconds: 80)
        let snapshot = diagnostics.snapshot()
        XCTAssertEqual(snapshot.firstScreenWindowCount, 1)
        XCTAssertEqual(snapshot.backgroundPreloadDeferredCount, 1)
        XCTAssertEqual(snapshot.averageBackgroundPreloadDeferredMilliseconds, 700)
        XCTAssertEqual(snapshot.readRequestOwnerCount, 1)
        XCTAssertEqual(snapshot.readRequestSharedCount, 1)
        XCTAssertEqual(snapshot.averageReadRequestMilliseconds, 105)
        XCTAssertEqual(snapshot.dynamicSnapshotSavedBytes, 4_096)
        XCTAssertEqual(snapshot.resumeWarmupHitCount, 1)
        XCTAssertEqual(snapshot.events.count, 2)
        XCTAssertFalse(snapshot.events.contains { $0.details.keys.contains("request") })
        diagnostics.reset()
        XCTAssertEqual(diagnostics.snapshot(), .empty)
    }
    func testAppRecommendHydrationPolicyLimitsFanoutByNetworkMode() {
        let normal = AppRecommendHydrationPolicy.resolve(isConservativeNetwork: false)
        XCTAssertEqual(normal.candidateLimit, 12)
        XCTAssertEqual(normal.concurrencyLimit, 4)
        let conservative = AppRecommendHydrationPolicy.resolve(isConservativeNetwork: true)
        XCTAssertEqual(conservative.candidateLimit, 6)
        XCTAssertEqual(conservative.concurrencyLimit, 2)
    }
    func testPlayerDiagnosticsTimestampFormatterMatchesISO8601UTC() {
        let referenceFormatter = ISO8601DateFormatter()
        let samples = [
            Date(timeIntervalSince1970: 0), Date(timeIntervalSince1970: 1_764_084_615),
            Date(timeIntervalSince1970: 1_795_564_800),
        ]
        for date in samples {
            XCTAssertEqual(
                PlayerDiagnosticsTimestampFormatter.iso8601UTCString(for: date), referenceFormatter.string(from: date))
        }
    }
    func testPlayerDiagnosticsLogMaintenanceTrimsOnNewlineBoundaryAndExcludesBackup() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "player-diagnostics-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let logURL = tempDir.appendingPathComponent("player-diagnostics.log")
        let lines = (0..<60).map { index in
            String(format: "2026-11-25T15:00:%02dZ event=sample idx=%03d payload=diagnostics\n", index % 60, index)
        }
        try lines.joined().write(to: logURL, atomically: true, encoding: .utf8)
        XCTAssertFalse(
            PlayerDiagnosticsLogMaintenance.trimIfNeeded(at: logURL, maximumBytes: 100_000, retainedBytes: 1_000))
        XCTAssertTrue(PlayerDiagnosticsLogMaintenance.trimIfNeeded(at: logURL, maximumBytes: 512, retainedBytes: 256))
        let trimmedData = try Data(contentsOf: logURL)
        XCTAssertLessThanOrEqual(trimmedData.count, 256)
        let trimmedText = try XCTUnwrap(String(data: trimmedData, encoding: .utf8))
        XCTAssertTrue(trimmedText.hasPrefix("2026-11-25T15:00:"))
        XCTAssertTrue(trimmedText.hasSuffix("idx=059 payload=diagnostics\n"))
        let resourceValues = try logURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(resourceValues.isExcludedFromBackup, true)
    }
    func testZoomyTemporaryMediaMaintenanceRemovesExpiredAndOverQuotaFiles() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "zoomy-media-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let now = Date(timeIntervalSince1970: 1_795_600_000)
        func writeFile(name: String, bytes: Int, ageSeconds: TimeInterval) throws -> URL {
            let url = tempDir.appendingPathComponent(name)
            try Data(repeating: 0x41, count: bytes).write(to: url)
            let mtime = now.addingTimeInterval(-ageSeconds)
            try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
            return url
        }
        let expiredURL = try writeFile(name: "expired.gif", bytes: 1024, ageSeconds: 25 * 3600)
        let oldestValidURL = try writeFile(name: "old-valid.gif", bytes: 1024, ageSeconds: 2 * 3600)
        let recentAURL = try writeFile(name: "recent-a.gif", bytes: 512, ageSeconds: 30 * 60)
        let recentBURL = try writeFile(name: "recent-b.gif", bytes: 512, ageSeconds: 5 * 60)
        let removed = ZoomyTemporaryMediaMaintenance.cleanupTemporaryFiles(
            in: tempDir, now: now, maximumAge: 24 * 3600, maximumFileCount: 2, maximumBytes: 10_000)
        XCTAssertEqual(removed, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: expiredURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldestValidURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recentAURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recentBURL.path))
    }
    func testCoalescedDiskPersistenceQueueCoalescesRapidWritesOffMainThreadAndPreservesFIFO() async {
        let persistence = CoalescedDiskPersistenceQueue(label: "cc.bili.tests.coalesced-persistence", delay: 0.25)
        let recorder = PersistenceTestRecorder()
        persistence.enqueueRead(
            {
                let isMain = Thread.isMainThread
                return isMain
            }, completion: { isMain in recorder.recordRead(onMainThread: isMain) })
        for value in 1...5 {
            persistence.scheduleWrite { recorder.recordWrite(value: value, onMainThread: Thread.isMainThread) }
        }
        await persistence.waitForPendingOperations()
        let snapshot = recorder.snapshot()
        XCTAssertEqual(snapshot.events, ["read", "write:5"])
        XCTAssertEqual(snapshot.writeCount, 1)
        XCTAssertFalse(snapshot.ranOnMainThread)
    }
    @MainActor func testRefreshRateManagerUsesTrackingModeAndPausesAcrossAppLifecycle() {
        XCTAssertEqual(RefreshRateManager.displayLinkRunLoopMode, .tracking)
        let manager = RefreshRateManager(observesApplicationLifecycle: false)
        defer { manager.disableForce120Hz() }
        XCTAssertFalse(manager.isForce120HzEnabled)
        XCTAssertFalse(manager.isDisplayLinkActive)
        manager.setForce120HzEnabled(true, persists: false)
        XCTAssertTrue(manager.isForce120HzEnabled)
        XCTAssertTrue(manager.isDisplayLinkActive)
        manager.handleAppWillResignActive()
        XCTAssertTrue(manager.isPausedForAppLifecycle)
        XCTAssertFalse(manager.isDisplayLinkActive)
        manager.handleAppDidBecomeActive()
        XCTAssertFalse(manager.isPausedForAppLifecycle)
        XCTAssertTrue(manager.isDisplayLinkActive)
        manager.setForce120HzEnabled(false, persists: false)
        XCTAssertFalse(manager.isForce120HzEnabled)
        XCTAssertFalse(manager.isDisplayLinkActive)
        manager.handleAppDidBecomeActive()
        XCTAssertFalse(manager.isDisplayLinkActive)
    }
    func testCachedDateParsersAndRedirectResolutionSession() throws {
        XCTAssertEqual(
            AccountMessagePayloadDecoder.date(timeText: "1764084615"), Date(timeIntervalSince1970: 1_764_084_615))
        XCTAssertNotNil(AccountMessagePayloadDecoder.date(timeText: "2026-11-25T16:00:00Z"))
        XCTAssertNotNil(AccountMessagePayloadDecoder.date(timeText: "2026-11-25 12:34:56"))
        XCTAssertNotNil(AccountMessagePayloadDecoder.date(timeText: "2026-11-25 12:34"))
        XCTAssertNotNil(AccountMessagePayloadDecoder.date(timeText: "2026/11/25 12:34:56"))
        XCTAssertNil(AccountMessagePayloadDecoder.date(timeText: "not-a-date"))
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let expectedHTTPDate = try XCTUnwrap(
            utcCalendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 16, minute: 0, second: 0)))
        XCTAssertEqual(RetryAfterHTTPDateParser.parse("Wed, 25 Nov 2026 16:00:00 GMT"), expectedHTTPDate)
        XCTAssertNil(RetryAfterHTTPDateParser.parse("invalid-http-date"))
        XCTAssertTrue(
            BiliURLSessionFactory.sharedRedirectResolutionSession
                === BiliURLSessionFactory.sharedRedirectResolutionSession)
        XCTAssertNil(BiliURLSessionFactory.sharedRedirectResolutionSession.configuration.urlCache)
    }
    func testPrecompiledRegexHelpersPreserveImageCacheIdentityHTMLAndLinkParsing() {
        let resizedCover = "https://i0.hdslb.com/bfs/archive/demo.jpg@480w_270h_75q.webp"
        XCTAssertEqual(
            resizedCover.biliImageCacheIdentityURLString(), "https://i0.hdslb.com/bfs/archive/demo.jpg#crop-178#src-480"
        )
        let boundedPreview = "https://i0.hdslb.com/bfs/archive/demo.jpg@1080w_1920h_0e.webp"
        XCTAssertEqual(
            boundedPreview.biliImageCacheIdentityURLString(),
            "https://i0.hdslb.com/bfs/archive/demo.jpg#fit@1080w_1920h_0e.webp")
        let plainCover = "https://i0.hdslb.com/bfs/archive/demo.jpg"
        XCTAssertEqual(plainCover.biliImageCacheIdentityURLString(), plainCover)
        XCTAssertEqual(
            "https://i0.hdslb.com/bfs/archive/demo.jpg?imageView2/2/w/600/h/400".biliImageURLPixelBucket, 640)
        XCTAssertEqual("纯文本标题".removingHTMLTags(), "纯文本标题")
        XCTAssertEqual("<em class=\"keyword\">测试</em>标题".removingHTMLTags(), "测试标题")
        XCTAssertTrue(BiliTextLinkExtractor.matches(in: "一条没有网址的普通评论").isEmpty)
        let extracted = BiliTextLinkExtractor.matches(in: "看看这个 https://b23.tv/abc123 挺不错")
        XCTAssertEqual(extracted.count, 1)
        XCTAssertEqual(extracted.first?.url.absoluteString, "https://b23.tv/abc123")
    }
    func testCacheableAPIResponseExcludesNonZeroBiliErrorCodes() throws {
        let ok = try JSONDecoder.bili.decode(
            BiliResponse<EmptyBiliPayload>.self, from: Data(#"{"code":0,"message":"0","data":{}}"#.utf8))
        let error = try JSONDecoder.bili.decode(
            BiliResponse<EmptyBiliPayload>.self, from: Data(#"{"code":-500,"message":"暂不可用"}"#.utf8))
        XCTAssertTrue(ok.shouldCacheResponseData)
        XCTAssertFalse(error.shouldCacheResponseData)
    }
    @MainActor func testPlaybackHitchMonitorStaysIdleUnlessOverlayOrSelfTestEnabled() {
        let defaults = makeUserDefaults()
        let owner = NSObject()
        let monitor = PlaybackHitchMonitor.shared
        monitor.stop(owner: owner)
        XCTAssertFalse(
            PlaybackHitchMonitor.shouldMonitor(isPerformanceOverlayEnabled: false, isSelfTestRequested: false))
        XCTAssertTrue(PlaybackHitchMonitor.shouldMonitor(isPerformanceOverlayEnabled: true, isSelfTestRequested: false))
        XCTAssertTrue(PlaybackHitchMonitor.shouldMonitor(isPerformanceOverlayEnabled: false, isSelfTestRequested: true))
        monitor.start(
            owner: owner, metricsID: "test-hitch-off", quality: 80, dynamicRange: .sdr, userDefaults: defaults,
            isSelfTestRequested: false)
        XCTAssertFalse(monitor.isMonitoringActive)
        defaults.set(true, forKey: LibraryStore.playerPerformanceOverlayEnabledKey)
        monitor.start(
            owner: owner, metricsID: "test-hitch-on", quality: 125, dynamicRange: .hdr10, userDefaults: defaults,
            isSelfTestRequested: false)
        XCTAssertTrue(monitor.isMonitoringActive)
        defaults.set(false, forKey: LibraryStore.playerPerformanceOverlayEnabledKey)
        monitor.stopIfMonitoringDisabled(userDefaults: defaults, isSelfTestRequested: false)
        XCTAssertFalse(monitor.isMonitoringActive)
    }
    @MainActor func testLibraryStoreColdStartSkipsRedundantWritesAndDefersPlaybackProgressDecode() throws {
        let suiteName = "cc.bili.tests.library-cold-start.\(UUID().uuidString)"
        let trackingDefaults = WriteTrackingUserDefaults(suiteName: suiteName)!
        trackingDefaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }
        // First initialization settles one-time migration flags.
        let seededStore = LibraryStore(userDefaults: trackingDefaults)
        let sampleVideo = VideoItem(
            bvid: "BV1xx411c7mD", aid: 170001, title: "Cold Start Test", pic: nil, desc: nil, duration: 600,
            pubdate: nil, owner: nil, stat: nil, cid: 279786, pages: nil, dimension: nil)
        let storedProgress = [
            sampleVideo.bvid: StoredPlaybackProgress(
                bvid: sampleVideo.bvid, cid: 279786, playbackTime: 120, playbackDuration: 600, updatedAt: Date())
        ]
        trackingDefaults.set(try JSONEncoder().encode(storedProgress), forKey: "cc.bili.playback.progressByBVID.v1")
        _ = seededStore
        trackingDefaults.resetCounters()
        // Second cold start must not dirty UserDefaults or eagerly decode playback progress.
        let coldStartStore = LibraryStore(userDefaults: trackingDefaults)
        XCTAssertEqual(trackingDefaults.writeCount, 0)
        XCTAssertEqual(trackingDefaults.removeCount, 0)
        XCTAssertFalse(coldStartStore.hasDecodedPlaybackProgress)
        let resumeTime = coldStartStore.localPlaybackResumeTime(for: sampleVideo, cid: 279786, duration: 600)
        XCTAssertTrue(coldStartStore.hasDecodedPlaybackProgress)
        XCTAssertEqual(resumeTime, 120)
    }
    @MainActor func testRemoteImageDisplayMemoryCacheUpdatesBudgetOnExplicitRefreshAndTracksSyncHits() {
        let cache = RemoteImageDisplayMemoryCache.shared
        cache.clear()
        cache.resetDiagnostics()
        cache.refreshAdaptiveBudget(isLowPowerModeEnabled: true, thermalState: .nominal)
        XCTAssertEqual(cache.currentBudgetLimits.countLimit, 80)
        XCTAssertEqual(cache.currentBudgetLimits.costLimit, 12 * 1024 * 1024)
        cache.refreshAdaptiveBudget(isLowPowerModeEnabled: false, thermalState: .nominal)
        XCTAssertEqual(cache.currentBudgetLimits.countLimit, 360)
        XCTAssertEqual(cache.currentBudgetLimits.costLimit, 64 * 1024 * 1024)
        let wasRecording = RemoteImageDiagnosticsSettings.isRecordingEnabled
        RemoteImageDiagnosticsSettings.setEnabled(true)
        defer {
            RemoteImageDiagnosticsSettings.setEnabled(wasRecording)
            cache.refreshAdaptiveBudget()
            cache.clear()
            cache.resetDiagnostics()
        }
        cache.recordSyncDisplayHitIfRecording()
        XCTAssertEqual(cache.statistics().hits, 1)
    }
    func testBiliFormattersThreadSafeDateFormattingMatchesExpectedFormats() async {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let currentYear = calendar.component(.year, from: Date())
        let pastDate = calendar.date(from: DateComponents(year: currentYear - 1, month: 3, day: 5, hour: 9, minute: 7))!
        let pastTimestamp = Int(pastDate.timeIntervalSince1970)
        let expectedPastDate = "\(currentYear - 1)年3月5日"
        let expectedAccountDate = String(format: "%04d-03-05 09:07", currentYear - 1)
        await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    for _ in 0..<25 {
                        if BiliFormatters.publishDate(pastTimestamp) != expectedPastDate { return false }
                        if BiliFormatters.relativeTime(pastTimestamp) != expectedPastDate { return false }
                        if BiliFormatters.accountMessageDateTime(pastDate) != expectedAccountDate { return false }
                    }
                    return true
                }
            }
            for await ok in group { XCTAssertTrue(ok) }
        }
    }
    @MainActor func testRootAndDynamicRuntimeSettingsStoresIgnoreUnrelatedLibraryMutations() async {
        let defaults = makeUserDefaults()
        let libraryStore = LibraryStore(userDefaults: defaults)
        let rootStore = RootRuntimeSettingsStore()
        rootStore.bind(libraryStore)
        let dynamicStore = DynamicRuntimeSettingsStore(libraryStore: libraryStore)
        var rootChangeCount = 0
        var dynamicChangeCount = 0
        let rootCancellable = rootStore.objectWillChange.sink { _ in rootChangeCount += 1 }
        let dynamicCancellable = dynamicStore.objectWillChange.sink { _ in dynamicChangeCount += 1 }
        defer {
            rootCancellable.cancel()
            dynamicCancellable.cancel()
        }
        // Unrelated mutations must not fan out to RootTabView or DynamicView.
        libraryStore.setPreferredVideoQuality(80)
        libraryStore.setDanmakuEnabled(!libraryStore.danmakuEnabled)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(rootChangeCount, 0)
        XCTAssertEqual(dynamicChangeCount, 0)
        // Relevant mutations must propagate to their respective snapshot stores only.
        _ = libraryStore.setAppTintColorHex("#007AFF")
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(rootChangeCount, 1)
        XCTAssertEqual(dynamicChangeCount, 0)
        XCTAssertEqual(rootStore.snapshot.appTintColorHex, "#007AFF")
        let nextLayout: DynamicFeedLayoutMode = libraryStore.dynamicFeedLayoutMode == .waterfall ? .list : .waterfall
        libraryStore.setDynamicFeedLayoutMode(nextLayout)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(rootChangeCount, 1)
        XCTAssertEqual(dynamicChangeCount, 1)
        XCTAssertEqual(dynamicStore.dynamicFeedLayoutMode, nextLayout)
    }
    @MainActor func testDynamicFeedCellStoreReusesUnchangedItemsAndPlannerSupportsCellModels() throws {
        func makeItem(id: String, text: String, width: Int? = nil, height: Int? = nil) throws -> DynamicFeedItem {
            let drawJSON: String
            if let width, let height {
                drawJSON = """
                    "major":{"type":"MAJOR_TYPE_DRAW","draw":{"id":1,"items":[{"src":"https://i0.hdslb.com/bfs/new_dyn/\(id).jpg","width":\(width),"height":\(height)}]}}
                    """
            } else { drawJSON = "\"major\":null" }
            let json = """
                {
                  "id_str": "\(id)",
                  "type": "DYNAMIC_TYPE_DRAW",
                  "modules": {
                    "module_author": {"mid": 1001, "name": "Tester", "face": "https://i0.hdslb.com/bfs/face/test.jpg", "pub_time": "1分钟前"},
                    "module_dynamic": {
                      "desc": {"text": "\(text)", "rich_text_nodes": [{"type": "RICH_TEXT_NODE_TYPE_TEXT", "text": "\(text)"}]},
                      \(drawJSON)
                    }
                  }
                }
                """
            return try JSONDecoder.bili.decode(DynamicFeedItem.self, from: Data(json.utf8))
        }
        let item1 = try makeItem(id: "dyn-1", text: "第一条", width: 800, height: 1200)
        let item2 = try makeItem(id: "dyn-2", text: "第二条", width: 1200, height: 800)
        let item3 = try makeItem(id: "dyn-3", text: "第三条")
        var store = DynamicFeedCellStore()
        let page1Cells = store.update(with: [item1, item2])
        XCTAssertEqual(page1Cells.count, 2)
        XCTAssertEqual(store.buildCount, 2)
        XCTAssertEqual(store.reuseCount, 0)
        // Appending page 2 must reuse page 1 display models without rebuilding them.
        let page2Cells = store.update(with: [item1, item2, item3])
        XCTAssertEqual(page2Cells.count, 3)
        XCTAssertEqual(store.buildCount, 3)
        XCTAssertEqual(store.reuseCount, 2)
        // Changing item2 content must rebuild only item2 while reusing item1 and item3.
        let updatedItem2 = try makeItem(id: "dyn-2", text: "第二条已更新", width: 1200, height: 800)
        let mutatedCells = store.update(with: [item1, updatedItem2, item3])
        XCTAssertEqual(mutatedCells[1].display.topLevelDisplayText, "第二条已更新")
        XCTAssertEqual(store.buildCount, 4)
        XCTAssertEqual(store.reuseCount, 4)
        // Invalidate (used on explicit pull-to-refresh) forces fresh display models.
        store.invalidate()
        let refreshedCells = store.update(with: [item1, updatedItem2])
        XCTAssertEqual(refreshedCells.count, 2)
        XCTAssertEqual(store.buildCount, 6)
        XCTAssertEqual(store.reuseCount, 4)
        // Waterfall planner cell-model overload keeps existing columns stable across pagination.
        let planner = DynamicWaterfallLayoutPlanner()
        let initialColumns = planner.columns(for: page1Cells, columnCount: 2, cardWidth: 180)
        var columnByID: [String: Int] = [:]
        for (colIndex, colCells) in initialColumns.enumerated() {
            for cell in colCells { columnByID[cell.id] = colIndex }
        }
        let expandedColumns = planner.columns(for: page2Cells, columnCount: 2, cardWidth: 180)
        XCTAssertEqual(expandedColumns.flatMap { $0 }.count, 3)
        for (colIndex, colCells) in expandedColumns.enumerated() {
            for cell in colCells { if let expectedCol = columnByID[cell.id] { XCTAssertEqual(colIndex, expectedCol) } }
        }
    }
    @MainActor func testPerformanceAcceptanceSelfTestLocalChecksAndReportFormattingArePrivacySafe() async {
        let coldStart = PerformanceAcceptanceSelfTestRunner.runLibraryColdStartCheck()
        XCTAssertEqual(coldStart.status, .pass)
        let isolation = await PerformanceAcceptanceSelfTestRunner.runRuntimeSnapshotIsolationCheck()
        XCTAssertEqual(isolation.status, .pass)
        let dynamicBench = PerformanceAcceptanceSelfTestRunner.runDynamicCellStoreBenchmark()
        XCTAssertEqual(dynamicBench.status, .pass)
        let imageAndFormat = await PerformanceAcceptanceSelfTestRunner.runImageCacheAndFormatterBenchmark()
        XCTAssertEqual(imageAndFormat.status, .pass)
        let thumbnailSavings = await PerformanceAcceptanceSelfTestRunner.runCDNThumbnailSavingsCheck(
            sampleCoverURLString: nil)
        XCTAssertEqual(thumbnailSavings.status, .pass)
        XCTAssertTrue(thumbnailSavings.metrics.contains(.init(key: "prefetchAligned", value: "true")))
        let testDefaults = makeUserDefaults()
        let testLibrary = LibraryStore(userDefaults: testDefaults)
        testLibrary.setHomeRecommendFeedSourcePreference(.app)
        let testKeychain = KeychainStore.inMemory(service: "SelfTestStatic.\(UUID().uuidString)")
        let testSessionStore = SessionStore(keychain: testKeychain)
        let testAPI = BiliAPIClient(
            session: URLSession(configuration: .ephemeral), sessionStore: testSessionStore, libraryStore: testLibrary,
            homeRecommendDiagnosticsStore: .shared)
        let loadingAccel = await PerformanceAcceptanceSelfTestRunner.runLoadingAccelerationCheck(
            api: testAPI, libraryStore: testLibrary, exercisesLiveHandoff: false)
        XCTAssertEqual(loadingAccel.status, .pass)
        XCTAssertTrue(loadingAccel.metrics.contains(.init(key: "deferNav", value: "true")))
        XCTAssertTrue(loadingAccel.metrics.contains(.init(key: "commentPolicy", value: "260ms/700ms")))
        XCTAssertTrue(loadingAccel.metrics.contains(.init(key: "relatedPolicy", value: "180ms/450ms")))
        let homeSnapshotCheck = await PerformanceAcceptanceSelfTestRunner.runHomeColdStartSnapshotCheck(
            libraryStore: testLibrary, sessionStore: testSessionStore)
        XCTAssertEqual(homeSnapshotCheck.status, .pass)
        XCTAssertTrue(homeSnapshotCheck.metrics.contains(.init(key: "scrollBannerGuard", value: "pass")))
        let cdnCheck = await PerformanceAcceptanceSelfTestRunner.runCDNRoutingAndThroughputCheck(
            api: testAPI, libraryStore: testLibrary, exercisesLiveProbe: false)
        XCTAssertEqual(cdnCheck.status, .pass)
        XCTAssertTrue(cdnCheck.metrics.contains(.init(key: "akamaiIntact", value: "true")))
        XCTAssertTrue(cdnCheck.metrics.contains(.init(key: "pcdnAvoided", value: "true")))
        XCTAssertTrue(cdnCheck.metrics.contains(.init(key: "throughputSort", value: "true")))
        let codecCheck = PerformanceAcceptanceSelfTestRunner.runVideoCodecDefaultAndAV1GateCheck(
            libraryStore: testLibrary)
        XCTAssertEqual(codecCheck.status, .pass)
        XCTAssertTrue(codecCheck.metrics.contains(.init(key: "unsupportedFallback", value: "HEVC→H.264")))
        let logSummary = PerformanceAcceptancePlayerLogAnalyzer.analyze(
            lines: [
                "2026-11-26T04:00:00Z [首帧分段] bvid=BV1xx title=私密标题 https://secret.example.com?SESSDATA=abc detail=120ms playurl=210ms prepare=95ms firstFrame=420ms q=80 cdn=automatic network=wifi",
                "2026-11-26T04:00:02Z [首帧调度] bvid=BV1xx title=噪音行 shouldBeIgnored",
                "2026-11-26T04:00:05Z [卡顿] hdrPlaybackHitch q=80 fps=60.0",
                "2026-11-26T04:00:10Z [起播] piliPlusWebpageHedge cancelled beforeStart",
                "2026-11-26T04:00:11Z [起播] piliPlusStylePlayURL failed reason=api-400",
            ], fileSizeBytes: 2048)
        XCTAssertEqual(logSummary.hitchEventCount, 1)
        XCTAssertEqual(logSummary.api400Count, 1)
        XCTAssertEqual(logSummary.webpageHedgeTotalCount, 1)
        XCTAssertEqual(logSummary.webpageHedgeBeforeStartCancelCount, 1)
        XCTAssertEqual(logSummary.recentFirstFrameLines.count, 1)
        let report = PerformanceAcceptanceReport(
            generatedAt: Date(timeIntervalSince1970: 1_764_130_000), appVersion: "2.0", buildNumber: "234",
            deviceModel: "iPhone19,7", osVersion: "27.0", networkClass: "Wi-Fi", thermalState: "nominal",
            isLowPowerMode: false, force120HzEnabled: true, performanceOverlayEnabled: false,
            remoteImageDiagnosticsEnabled: false, isLoggedIn: true, totalElapsedMilliseconds: 3_210,
            checks: [coldStart, isolation, dynamicBench, imageAndFormat, thumbnailSavings, loadingAccel],
            startupBaselineLines: ["2026-11-26T04:00:00Z | 首交互=45ms · 首页首数=280ms"], playerLogSummary: logSummary)
        let markdown = report.formattedMarkdownReport()
        XCTAssertTrue(markdown.contains("# cilicili 真机性能验收报告"))
        XCTAssertTrue(markdown.contains("PASS 6 / WARN 0 / FAIL 0 / SKIP 0"))
        XCTAssertTrue(markdown.contains("playurl=210ms"))
        XCTAssertTrue(markdown.contains("firstFrame=420ms"))
        XCTAssertFalse(markdown.contains("SESSDATA"))
        XCTAssertFalse(markdown.contains("https://"))
        XCTAssertFalse(markdown.contains("私密标题"))
        XCTAssertFalse(markdown.contains("shouldBeIgnored"))
    }
    func testDynamicWaterfallCoverThumbnailSizingUsesWebpAndAlignsWithPrefetchBucket() throws {
        let rawVideoCover = "https://i0.hdslb.com/bfs/archive/waterfall-video-cover.jpg"
        let iphoneVideoCover = try XCTUnwrap(
            DynamicWaterfallCoverThumbnailSizing.resolveCoverRequest(
                rawURLString: rawVideoCover, isDrawPhoto: false, cardWidth: 180, mediaHeight: 101,
                aspectRatio: 16.0 / 9.0))
        XCTAssertEqual(iphoneVideoCover.targetPixelSize, 480)
        XCTAssertEqual(
            iphoneVideoCover.url.absoluteString, rawVideoCover.biliCoverThumbnailURL(width: 480, height: 270))
        XCTAssertTrue(iphoneVideoCover.url.absoluteString.hasSuffix(".avif"))
        XCTAssertEqual(iphoneVideoCover.fallbackURL?.absoluteString, rawVideoCover)
        let rawDrawPhoto = "https://i0.hdslb.com/bfs/new_dyn/portrait-photo.png"
        let drawPhotoRequest = try XCTUnwrap(
            DynamicWaterfallCoverThumbnailSizing.resolveCoverRequest(
                rawURLString: rawDrawPhoto, isDrawPhoto: true, cardWidth: 180, mediaHeight: 240, aspectRatio: 0.75))
        XCTAssertEqual(drawPhotoRequest.targetPixelSize, 480)
        XCTAssertEqual(drawPhotoRequest.url.absoluteString, rawDrawPhoto.biliImageThumbnailURL(maxSide: 480))
        XCTAssertEqual(drawPhotoRequest.fallbackURL?.absoluteString, rawDrawPhoto)
        let ipadVideoCover = try XCTUnwrap(
            DynamicWaterfallCoverThumbnailSizing.resolveCoverRequest(
                rawURLString: rawVideoCover, isDrawPhoto: false, cardWidth: 320, mediaHeight: 180,
                aspectRatio: 16.0 / 9.0))
        XCTAssertEqual(ipadVideoCover.targetPixelSize, 720)
        XCTAssertEqual(ipadVideoCover.url.absoluteString, rawVideoCover.biliCoverThumbnailURL(width: 720, height: 405))
        let externalCover = "https://cdn.example.com/custom-cover.jpg"
        let externalRequest = try XCTUnwrap(
            DynamicWaterfallCoverThumbnailSizing.resolveCoverRequest(
                rawURLString: externalCover, isDrawPhoto: false, cardWidth: 180, mediaHeight: 101,
                aspectRatio: 16.0 / 9.0))
        XCTAssertEqual(externalRequest.url.absoluteString, externalCover)
        XCTAssertNil(externalRequest.fallbackURL)
    }
    @MainActor func testInitialRecommendPrewarmHandsOffOnceAndCoalescesInFlight() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let inFlightGate = PrewarmInFlightGate()
        let sequenceBox = PrewarmSequenceCounter()
        HomePrewarmMockURLProtocol.install { request in
            guard let url = request.url, url.path == "/x/v2/feed/index" else { throw URLError(.badURL) }
            let seq = sequenceBox.next()
            if seq == 3 { inFlightGate.markEnteredAndWaitForRelease() }
            let body =
                #"{"code":0,"data":{"item":[{"id":\#(seq),"bvid":"BV1Prewarm\#(seq)","title":"推荐\#(seq)","goto":"av","idx":\#(seq * 10)}]}}"#
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
            return (response, Data(body.utf8))
        }
        defer { HomePrewarmMockURLProtocol.reset() }
        let keychain = KeychainStore.inMemory(service: "ResourceLoadingExperimentTests.\(UUID().uuidString)")
        try keychain.save("SESSDATA=session-value; DedeUserID=1001", for: "LOGIN_COOKIE_HEADER")
        try keychain.save("session-value", for: "SESSDATA")
        try keychain.save("app-access-key", for: "ACCESS_KEY")
        try keychain.save(LoginCredentialKind.web.rawValue, for: "LOGIN_CREDENTIAL_KIND")
        let sessionStore = SessionStore(keychain: keychain)
        try sessionStore.saveLoginCookies(["SESSDATA": "session-value", "DedeUserID": "1001"], credentialKind: .web)
        let libraryStore = LibraryStore(userDefaults: makeUserDefaults())
        libraryStore.setHomeRecommendFeedSourcePreference(.app)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HomePrewarmMockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let api = BiliAPIClient(
            session: session, sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared)
        // 1. Prewarm completes before first foreground fetch -> one-shot handoff consumes it, next fetch hits network.
        await api.prewarmInitialRecommendFeed()
        let first = try await api.fetchRecommendFeed(freshIndex: 0)
        XCTAssertEqual(first.map(\.bvid), ["BV1Prewarm1"])
        XCTAssertEqual(sequenceBox.current, 1)
        let second = try await api.fetchRecommendFeed(freshIndex: 0)
        XCTAssertEqual(second.map(\.bvid), ["BV1Prewarm2"])
        XCTAssertEqual(sequenceBox.current, 2)
        // 2. Foreground fetch joins while prewarm is still in flight -> shares 1 request and leaves no stale handoff.
        let prewarmTask = Task { await api.prewarmInitialRecommendFeed() }
        await inFlightGate.waitUntilEntered()
        let foregroundTask = Task { try await api.fetchRecommendFeed(freshIndex: 0) }
        try await Task.sleep(nanoseconds: 30_000_000)
        inFlightGate.release()
        await prewarmTask.value
        let coalesced = try await foregroundTask.value
        XCTAssertEqual(coalesced.map(\.bvid), ["BV1Prewarm3"])
        XCTAssertEqual(sequenceBox.current, 3)
        let afterCoalesced = try await api.fetchRecommendFeed(freshIndex: 0)
        XCTAssertEqual(afterCoalesced.map(\.bvid), ["BV1Prewarm4"])
        XCTAssertEqual(sequenceBox.current, 4)
        // 3. Resetting recommend state clears any unconsumed prewarm result.
        await api.prewarmInitialRecommendFeed()
        XCTAssertEqual(sequenceBox.current, 5)
        await api.resetHomeRecommendState()
        let afterReset = try await api.fetchRecommendFeed(freshIndex: 0)
        XCTAssertEqual(afterReset.map(\.bvid), ["BV1Prewarm6"])
        XCTAssertEqual(sequenceBox.current, 6)
    }
    func testAppDependenciesColdStartPrefetchAndWBIWarmupPolicies() {
        XCTAssertFalse(AppDependencies.needsImmediateWBIWarmup(for: .app))
        XCTAssertTrue(AppDependencies.needsImmediateWBIWarmup(for: .web))
        XCTAssertTrue(
            AppDependencies.shouldRunEarlyHomeRecommendPrefetch(
                feedSource: .app, guestModeEnabled: false, arguments: ["bili"], environment: [:]))
        XCTAssertTrue(
            AppDependencies.shouldRunEarlyHomeRecommendPrefetch(
                feedSource: .web, guestModeEnabled: false, arguments: ["bili", "--start-tab", "home"], environment: [:])
        )
        XCTAssertFalse(
            AppDependencies.shouldRunEarlyHomeRecommendPrefetch(
                feedSource: .web, guestModeEnabled: true, arguments: ["bili"], environment: [:]))
        XCTAssertFalse(
            AppDependencies.shouldRunEarlyHomeRecommendPrefetch(
                feedSource: .app, guestModeEnabled: false, arguments: ["bili"],
                environment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"]))
        XCTAssertFalse(
            AppDependencies.shouldRunEarlyHomeRecommendPrefetch(
                feedSource: .app, guestModeEnabled: false, arguments: ["bili", "--start-detail"], environment: [:]))
        XCTAssertFalse(
            AppDependencies.shouldRunEarlyHomeRecommendPrefetch(
                feedSource: .app, guestModeEnabled: false, arguments: ["bili", "--start-tab", "dynamic"],
                environment: [:]))
    }
    func testPostFirstFrameStaggeredDelaysPrioritizeVideoPlayback() {
        XCTAssertEqual(
            VideoDetailViewModel.postFirstFrameCommentDelayNanoseconds(shouldPreferConservativePlayback: false),
            260_000_000)
        XCTAssertEqual(
            VideoDetailViewModel.postFirstFrameCommentDelayNanoseconds(shouldPreferConservativePlayback: true),
            700_000_000)
        XCTAssertEqual(
            VideoDetailViewModel.postFirstFrameRelatedDelayNanoseconds(shouldPreferConservativePlayback: false),
            180_000_000)
        XCTAssertEqual(
            VideoDetailViewModel.postFirstFrameRelatedDelayNanoseconds(shouldPreferConservativePlayback: true),
            450_000_000)
    }
    func testVideoRangeCacheAdoptTempFileMovesAtomicallyWithoutHotMemoryMmapAndDeduplicatesCDNMirrors() async throws {
        let rootURL = FileManager.default.temporaryDirectory.appendingPathComponent(
            "VideoRangeAdoptTest-\(UUID().uuidString)", isDirectory: true)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "VideoRangeAdoptTemp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: rootURL)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let cache = VideoRangeCache(rootURL: rootURL)
        await cache.waitForPendingDiskWrites()

        let aliURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/12/34/998877665/998877665-1-30080.m4s?sign=a")
        )
        let cosURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/12/34/998877665/998877665-1-30080.m4s?sign=b")
        )
        let payload = Data((0..<65_536).map { UInt8($0 & 0xFF) })
        let range = HTTPByteRange(start: 0, endInclusive: Int64(payload.count - 1))
        let tempFileURL = tempDir.appendingPathComponent("segment.tmp")
        try payload.write(to: tempFileURL)

        let adopted = await cache.adoptTempFile(at: tempFileURL, url: aliURL, additionalURLs: [cosURL], range: range)
        XCTAssertTrue(adopted)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempFileURL.path))

        // Adopting a temp file must not populate hotMemoryEntries with an unlinked temp mmap,
        // and canonical CDN mirrors must collapse into a single file on disk.
        let hotBeforeRead = await cache.hotMemoryStatistics()
        XCTAssertEqual(hotBeforeRead.entryCount, 0)
        XCTAssertEqual(hotBeforeRead.bytes, 0)

        let diskStats = await cache.statistics()
        XCTAssertEqual(diskStats.entryCount, 1)
        XCTAssertEqual(diskStats.estimatedBytes, payload.count)

        let subrange = HTTPByteRange(start: 1024, endInclusive: 4095)
        let subrangeData = await cache.data(url: cosURL, range: subrange)
        XCTAssertEqual(subrangeData, payload.subdata(in: 1024..<4096))

        let fullData = await cache.data(url: cosURL, range: range)
        XCTAssertEqual(fullData, payload)
        await cache.clear()
    }
    func testVideoRangeCacheAsyncTrimAndClearOperateAsynchronously() async throws {
        let rootURL = FileManager.default.temporaryDirectory.appendingPathComponent(
            "VideoRangeAsyncTrim-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let cache = VideoRangeCache(rootURL: rootURL)
        await cache.waitForPendingDiskWrites()

        let firstURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/10/20/111111111/111111111-1-30080.m4s?sign=1")
        )
        let secondURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/10/20/222222222/222222222-1-30080.m4s?sign=2")
        )
        let chunkA = Data(repeating: 0x11, count: 4096)
        let chunkB = Data(repeating: 0x22, count: 4096)
        let range = HTTPByteRange(start: 0, endInclusive: 4095)

        await cache.store(chunkA, url: firstURL, range: range)
        try await Task.sleep(nanoseconds: 15_000_000)
        await cache.store(chunkB, url: secondURL, range: range)
        await cache.waitForPendingDiskWrites()
        await cache.clearHotMemoryCache()

        await cache.trim(to: 4096)
        let afterTrim = await cache.statistics()
        XCTAssertEqual(afterTrim.estimatedBytes, 4096)
        let firstAfterTrim = await cache.data(url: firstURL, range: range)
        let secondAfterTrim = await cache.data(url: secondURL, range: range)
        XCTAssertNil(firstAfterTrim)
        XCTAssertEqual(secondAfterTrim, chunkB)

        await cache.clear()
        let afterClear = await cache.statistics()
        XCTAssertEqual(afterClear.estimatedBytes, 0)
        let secondAfterClear = await cache.data(url: secondURL, range: range)
        XCTAssertNil(secondAfterClear)
    }
    func testLocalHLSProxyServerDeduplicatesCacheLookupURLsByCanonicalMediaIdentity() throws {
        let aliURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/12/34/567890123/567890123-1-30080.m4s?sign=a")
        )
        let cosURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/12/34/567890123/567890123-1-30080.m4s?sign=b")
        )
        let hwURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/12/34/567890123/567890123-1-30080.m4s?sign=c")
        )
        let otherStreamURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/12/34/567890123/567890123-1-30280.m4s?sign=a")
        )
        let customA = try XCTUnwrap(URL(string: "https://cdn-a.example.invalid/video/1.m4s?t=1"))
        let customB = try XCTUnwrap(URL(string: "https://cdn-b.example.invalid/video/1.m4s?t=2"))

        let deduplicated = LocalHLSProxyServer.deduplicatedCacheLookupURLs(
            [aliURL, cosURL, hwURL, otherStreamURL, customA, customB])
        XCTAssertEqual(deduplicated, [aliURL, otherStreamURL, customA, customB])
    }
    func testVideoRangeCacheMemoryOnlyPolicyServesHotMemoryWithoutWritingToDisk() async throws {
        let rootURL = FileManager.default.temporaryDirectory.appendingPathComponent(
            "VideoRangeMemoryOnly-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let cache = VideoRangeCache(rootURL: rootURL)
        await cache.waitForPendingDiskWrites()

        let urlA = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/12/34/776655443/776655443-1-30080.m4s?sign=a")
        )
        let urlB = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/12/34/776655443/776655443-1-30080.m4s?sign=b")
        )
        let payload = Data((0..<8192).map { UInt8($0 & 0xFF) })
        let range = HTTPByteRange(start: 100_000, endInclusive: 108_191)

        await cache.store(payload, url: urlA, range: range, storagePolicy: .memoryOnly)
        await cache.waitForPendingDiskWrites()

        let hotStats = await cache.hotMemoryStatistics()
        XCTAssertEqual(hotStats.entryCount, 1)
        XCTAssertEqual(hotStats.bytes, payload.count)
        let diskStats = await cache.statistics()
        XCTAssertEqual(diskStats.estimatedBytes, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootURL.path))

        let exactHit = await cache.data(url: urlB, range: range)
        XCTAssertEqual(exactHit, payload)
        let subrangeHit = await cache.data(url: urlB, range: HTTPByteRange(start: 101_000, endInclusive: 101_999))
        XCTAssertEqual(subrangeHit, payload.subdata(in: 1000..<2000))

        let externalRange = HTTPByteRange(start: 200_000, endInclusive: 204_095)
        let externalPayload = Data(repeating: 0x5A, count: 4096)
        let reservation = await cache.reserveExternalFetch(
            url: urlA, range: externalRange, maxCacheBytes: LocalHLSProxyServer.maxNonStartupMemoryOnlyStreamingCacheBytes)
        guard case .reserved(let token) = reservation else {
            return XCTFail("Expected external fetch reservation")
        }
        await cache.finishExternalFetch(token, data: externalPayload, storagePolicy: .memoryOnly)
        await cache.waitForPendingDiskWrites()

        let fetchedRange = HTTPByteRange(start: 300_000, endInclusive: 302_047)
        let fetchedPayload = Data(repeating: 0x3C, count: 2048)
        let loaded = try await cache.cachedOrFetch(
            url: urlA, range: fetchedRange, storagePolicy: .memoryOnly
        ) {
            fetchedPayload
        }
        XCTAssertEqual(loaded, fetchedPayload)
        await cache.waitForPendingDiskWrites()

        let diskAfterAll = await cache.statistics()
        XCTAssertEqual(diskAfterAll.estimatedBytes, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootURL.path))

        await cache.clearHotMemoryCache()
        let missAfterHotClear = await cache.data(url: urlA, range: range)
        XCTAssertNil(missAfterHotClear)
        let externalMissAfterHotClear = await cache.data(url: urlA, range: externalRange)
        XCTAssertNil(externalMissAfterHotClear)
    }
    func testLocalHLSProxySegmentCachePolicyRestrictsDiskPersistenceToStartupSegments() throws {
        let startupPaths = [
            "/s1/media/video/v0/init.mp4",
            "/s1/media/audio/a0/init.mp4",
            "/s1/media/video/v0/segment-0.m4s",
            "/s1/media/video/v0/segment-1.m4s",
            "/s1/media/audio/a0/segment-0.m4s",
            "/s1/media/audio/a0/segment-1.m4s",
        ]
        for path in startupPaths {
            let policy = LocalHLSProxyServer.segmentCachePolicy(for: path)
            XCTAssertEqual(policy.storagePolicy, .memoryAndDisk, "Expected disk persistence for \(path)")
            XCTAssertEqual(policy.streamingCacheLimitBytes, LocalHLSProxyServer.maxStreamingCacheBytes)
        }

        let sequentialPaths = [
            "/s1/media/video/v0/segment-2.m4s",
            "/s1/media/video/v0/segment-45.m4s",
            "/s1/media/audio/a0/segment-2.m4s",
            "/s1/media/audio/a0/segment-18.m4s",
        ]
        for path in sequentialPaths {
            let policy = LocalHLSProxyServer.segmentCachePolicy(for: path)
            XCTAssertEqual(policy.storagePolicy, .memoryOnly, "Expected memory-only policy for \(path)")
            XCTAssertEqual(
                policy.streamingCacheLimitBytes,
                LocalHLSProxyServer.maxNonStartupMemoryOnlyStreamingCacheBytes)
        }

        // Large sequential segments (> 1.5 MB) must bypass VideoRangeStreamCacheCollector so they
        // never create temp files or spill to disk.
        let sequentialPolicy = LocalHLSProxyServer.segmentCachePolicy(for: "/s1/media/video/v0/segment-5.m4s")
        let largeSegmentRange = HTTPByteRange(start: 0, endInclusive: 3_999_999)
        XCTAssertNil(
            VideoRangeStreamCacheCollector(
                range: largeSegmentRange, cacheLimit: sequentialPolicy.streamingCacheLimitBytes))

        let mediumSegmentRange = HTTPByteRange(start: 0, endInclusive: 1_000_000)
        let collector = try XCTUnwrap(
            VideoRangeStreamCacheCollector(
                range: mediumSegmentRange, cacheLimit: sequentialPolicy.streamingCacheLimitBytes))
        try collector.append(Data(repeating: 0x11, count: 64))
        let payload = try XCTUnwrap(try collector.finish())
        guard case .data = payload else {
            return XCTFail("Expected in-memory payload without temp file spill for <= 1.5 MB sequential segment")
        }
    }
    func testHLSRemoteRangeStreamHandlerBackpressureSuspendsResumesAndUnblocksOnCancel() async throws {
        let counters = BackpressureCounterBox()
        let handler = HLSRemoteRangeStreamHandler(
            highWatermarkBytes: 1024,
            lowWatermarkBytes: 256,
            onSuspend: { counters.recordSuspend() },
            onResume: { counters.recordResume() })

        let chunk = Data(repeating: 0x7E, count: 512)
        handler.receive(data: chunk)
        XCTAssertFalse(handler.isBackpressureActive)
        XCTAssertEqual(counters.snapshot().suspends, 0)

        handler.receive(data: chunk)
        XCTAssertTrue(handler.isBackpressureActive)
        XCTAssertEqual(counters.snapshot().suspends, 1)

        handler.receive(data: chunk)
        XCTAssertEqual(handler.bufferedByteCount, 1536)
        XCTAssertEqual(counters.snapshot().suspends, 1)

        var iterator = handler.chunks.makeAsyncIterator()
        let first = try await iterator.next()
        XCTAssertEqual(first, chunk)
        XCTAssertTrue(handler.isBackpressureActive)
        XCTAssertEqual(counters.snapshot().resumes, 0)

        let second = try await iterator.next()
        XCTAssertEqual(second, chunk)
        XCTAssertTrue(handler.isBackpressureActive)
        XCTAssertEqual(counters.snapshot().resumes, 0)

        let third = try await iterator.next()
        XCTAssertEqual(third, chunk)
        XCTAssertFalse(handler.isBackpressureActive)
        XCTAssertEqual(counters.snapshot().resumes, 1)

        // Trigger backpressure again and ensure cancellation unsuspends and terminates cleanly.
        handler.receive(data: chunk)
        handler.receive(data: chunk)
        XCTAssertTrue(handler.isBackpressureActive)
        XCTAssertEqual(counters.snapshot().suspends, 2)

        handler.complete(error: CancellationError())
        XCTAssertFalse(handler.isBackpressureActive)
        XCTAssertEqual(counters.snapshot().resumes, 2)
        XCTAssertEqual(handler.bufferedByteCount, 0)
        do {
            _ = try await iterator.next()
            XCTFail("Expected CancellationError after cancel")
        } catch is CancellationError {}
    }
    func testResourceCacheLimitSettingsCacheTracksUserDefaultsUpdatesAndAutoTrimGateCoalesces() async {
        let defaults = UserDefaults.standard
        let originalEnabled = defaults.object(forKey: ResourceCacheLimitSettings.isEnabledKey)
        let originalMegabytes = defaults.object(forKey: ResourceCacheLimitSettings.megabytesKey)
        defer {
            if let originalEnabled {
                defaults.set(originalEnabled, forKey: ResourceCacheLimitSettings.isEnabledKey)
            } else {
                defaults.removeObject(forKey: ResourceCacheLimitSettings.isEnabledKey)
            }
            if let originalMegabytes {
                defaults.set(originalMegabytes, forKey: ResourceCacheLimitSettings.megabytesKey)
            } else {
                defaults.removeObject(forKey: ResourceCacheLimitSettings.megabytesKey)
            }
            ResourceCacheLimitSettings.invalidateCache()
        }

        defaults.set(true, forKey: ResourceCacheLimitSettings.isEnabledKey)
        defaults.set(512, forKey: ResourceCacheLimitSettings.megabytesKey)
        XCTAssertTrue(ResourceCacheLimitSettings.isEnabled)
        XCTAssertEqual(ResourceCacheLimitSettings.limitMegabytes, 512)
        XCTAssertEqual(ResourceCacheLimitSettings.limitBytes, 512 * 1024 * 1024)

        // Updating UserDefaults directly must immediately invalidate the lock-cached snapshot.
        defaults.set(false, forKey: ResourceCacheLimitSettings.isEnabledKey)
        XCTAssertFalse(ResourceCacheLimitSettings.isEnabled)
        XCTAssertNil(ResourceCacheLimitSettings.limitBytes)

        ResourceCacheLimitSettings.isEnabled = true
        ResourceCacheLimitSettings.limitMegabytes = 2048
        XCTAssertTrue(ResourceCacheLimitSettings.isEnabled)
        XCTAssertEqual(ResourceCacheLimitSettings.limitMegabytes, 2048)

        XCTAssertEqual(ResourceCacheAutoTrim.coalesceWindowNanoseconds, 10_000_000_000)

        let counter = RequestCounter()
        let gate = ResourceCacheAutoTrimGate(
            delayNanoseconds: 40_000_000,
            isEnabled: { true },
            action: { await counter.increment() })

        var acceptedCount = 0
        for _ in 0..<20 {
            if gate.schedule() { acceptedCount += 1 }
        }
        XCTAssertEqual(acceptedCount, 1)
        XCTAssertTrue(gate.isScheduled)

        let ranOnce = await eventually(timeout: .seconds(1)) {
            await counter.value == 1 && !gate.isScheduled
        }
        XCTAssertTrue(ranOnce)

        // Once reset, a subsequent burst schedules again cleanly.
        XCTAssertTrue(gate.schedule())
        let ranTwice = await eventually(timeout: .seconds(1)) {
            await counter.value == 2 && !gate.isScheduled
        }
        XCTAssertTrue(ranTwice)
    }
    private func makeUserDefaults() -> UserDefaults {
        let suiteName = "cc.bili.tests.resource-loading.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }
        return defaults
    }
}

private actor RequestCounter {
    private var count = 0
    func increment() { count += 1 }
    var value: Int { count }
}

private nonisolated final class BackpressureCounterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var suspends = 0
    private var resumes = 0
    func recordSuspend() { lock.withLock { suspends += 1 } }
    func recordResume() { lock.withLock { resumes += 1 } }
    func snapshot() -> (suspends: Int, resumes: Int) { lock.withLock { (suspends, resumes) } }
}

private actor CoalescerProbe {
    private(set) var started = false
    private(set) var cancelled = false
    private var handle: BiliNetworkTaskPriorityHandle?
    func recordStart(handle: BiliNetworkTaskPriorityHandle) {
        started = true
        self.handle = handle
    }
    func markCancelled() { cancelled = true }
    func currentPriority() -> Float? { handle?.currentPriority }
}

private final class PersistenceTestRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [String] = []
    private var writeCount = 0
    private var ranOnMainThread = false
    func recordRead(onMainThread: Bool) {
        lock.lock()
        events.append("read")
        ranOnMainThread = ranOnMainThread || onMainThread
        lock.unlock()
    }
    func recordWrite(value: Int, onMainThread: Bool) {
        lock.lock()
        events.append("write:\(value)")
        writeCount += 1
        ranOnMainThread = ranOnMainThread || onMainThread
        lock.unlock()
    }
    func snapshot() -> (events: [String], writeCount: Int, ranOnMainThread: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (events, writeCount, ranOnMainThread)
    }
}

private nonisolated final class WriteTrackingUserDefaults: UserDefaults, @unchecked Sendable {
    private let lock = NSLock()
    private var storedWriteCount = 0
    private var storedRemoveCount = 0
    var writeCount: Int { lock.withLock { storedWriteCount } }
    var removeCount: Int { lock.withLock { storedRemoveCount } }
    func resetCounters() {
        lock.withLock {
            storedWriteCount = 0
            storedRemoveCount = 0
        }
    }
    override func set(_ value: Any?, forKey defaultName: String) {
        lock.withLock { storedWriteCount += 1 }
        super.set(value, forKey: defaultName)
    }
    override func set(_ value: Bool, forKey defaultName: String) {
        lock.withLock { storedWriteCount += 1 }
        super.set(value, forKey: defaultName)
    }
    override func set(_ value: Int, forKey defaultName: String) {
        lock.withLock { storedWriteCount += 1 }
        super.set(value, forKey: defaultName)
    }
    override func set(_ value: Double, forKey defaultName: String) {
        lock.withLock { storedWriteCount += 1 }
        super.set(value, forKey: defaultName)
    }
    override func removeObject(forKey defaultName: String) {
        lock.withLock { storedRemoveCount += 1 }
        super.removeObject(forKey: defaultName)
    }
}

private nonisolated final class PrewarmSequenceCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int {
        lock.withLock {
            value += 1
            return value
        }
    }
    var current: Int { lock.withLock { value } }
}

private nonisolated final class PrewarmInFlightGate: @unchecked Sendable {
    private let lock = NSLock()
    private let releaseSemaphore = DispatchSemaphore(value: 0)
    private var hasEntered = false
    private var enteredContinuation: CheckedContinuation<Void, Never>?
    func markEnteredAndWaitForRelease() {
        let continuation: CheckedContinuation<Void, Never>? = lock.withLock {
            hasEntered = true
            let pending = enteredContinuation
            enteredContinuation = nil
            return pending
        }
        continuation?.resume()
        _ = releaseSemaphore.wait(timeout: .now() + 2)
    }
    func waitUntilEntered() async {
        await withCheckedContinuation { continuation in
            let shouldResumeImmediately: Bool = lock.withLock {
                if hasEntered { return true }
                enteredContinuation = continuation
                return false
            }
            if shouldResumeImmediately { continuation.resume() }
        }
    }
    func release() { releaseSemaphore.signal() }
}

private nonisolated final class HomePrewarmMockURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
    private static let lock = NSLock()
    private nonisolated(unsafe) static var handler: Handler?
    static func install(_ handler: @escaping Handler) { lock.withLock { self.handler = handler } }
    static func reset() { lock.withLock { self.handler = nil } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let activeHandler = Self.lock.withLock { Self.handler }
        guard let activeHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        do {
            let (response, data) = try activeHandler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
