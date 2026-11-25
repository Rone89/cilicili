import XCTest
@testable import bili

final class ResourceLoadingExperimentTests: XCTestCase {
    func testRemainingExperimentsCanBeDisabledIndividually() {
        let defaults = makeUserDefaults()

        XCTAssertEqual(
            ResourceLoadingExperiment.resumeWarmupWait(normalBudget: 0.12, userDefaults: defaults),
            0.22,
            accuracy: 0.001
        )

        defaults.set(false, forKey: ResourceLoadingExperiment.Feature.resumePacketWarmup.storageKey)
        XCTAssertFalse(ResourceLoadingExperiment.isFeatureEnabled(.resumePacketWarmup, in: defaults))
        XCTAssertEqual(
            ResourceLoadingExperiment.resumeWarmupWait(normalBudget: 0.12, userDefaults: defaults),
            0.12,
            accuracy: 0.001
        )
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
                URL(string: "https://api.bilibili.com/x/space/wbi/acc/info?mid=12345&wts=1700000001&w_rid=aaa111")
            )
        )
        first.timeoutInterval = 8
        first.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        var second = URLRequest(
            url: try XCTUnwrap(
                URL(string: "https://api.bilibili.com/x/space/wbi/acc/info?w_rid=bbb222&wts=1700000099&mid=12345")
            )
        )
        second.timeoutInterval = 20
        second.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        var differentUser = URLRequest(
            url: try XCTUnwrap(
                URL(string: "https://api.bilibili.com/x/space/wbi/acc/info?mid=99999&wts=1700000001&w_rid=aaa111")
            )
        )
        differentUser.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        XCTAssertEqual(
            BiliAPIClient.responseCacheKey(for: first),
            BiliAPIClient.responseCacheKey(for: second)
        )
        XCTAssertEqual(
            BiliAPIClient.readRequestCoalescingKey(for: first),
            BiliAPIClient.readRequestCoalescingKey(for: second)
        )
        XCTAssertNotEqual(
            BiliAPIClient.responseCacheKey(for: first),
            BiliAPIClient.responseCacheKey(for: differentUser)
        )
        XCTAssertNotEqual(
            BiliAPIClient.readRequestCoalescingKey(for: first),
            BiliAPIClient.readRequestCoalescingKey(for: differentUser)
        )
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

    func testURLSessionFactoryCompressionHeadersAndSharedMediaDownloadSession() {
        let apiHeaders = BiliURLSessionFactory.apiHeaders(
            referer: "https://www.bilibili.com",
            userAgent: nil,
            cookieHeader: ""
        )
        XCTAssertEqual(apiHeaders["Accept-Encoding"], "zstd, br, gzip, deflate")
        XCTAssertNil(BiliURLSessionFactory.imageHeaders()["Accept-Encoding"])
        XCTAssertNil(
            BiliURLSessionFactory.playbackHeaders(
                referer: "https://www.bilibili.com/",
                cookieHeader: nil
            )["Accept-Encoding"]
        )
        XCTAssertTrue(
            BiliURLSessionFactory.sharedMediaDownloadSession === BiliURLSessionFactory.sharedMediaDownloadSession
        )
    }

    private func eventually(
        timeout: Duration = .seconds(2),
        condition: @escaping @Sendable () async -> Bool
    ) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await condition()
    }

    func testDiagnosticsSummarizeEventsWithoutRequestIdentity() {
        let diagnostics = ResourceLoadingDiagnostics(
            maximumEventCount: 2,
            shouldRecord: { true }
        )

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
        XCTAssertEqual(normal.concurrencyLimit, 2)

        let conservative = AppRecommendHydrationPolicy.resolve(isConservativeNetwork: true)
        XCTAssertEqual(conservative.candidateLimit, 6)
        XCTAssertEqual(conservative.concurrencyLimit, 1)
    }

    func testPlayerDiagnosticsTimestampFormatterMatchesISO8601UTC() {
        let referenceFormatter = ISO8601DateFormatter()
        let samples = [
            Date(timeIntervalSince1970: 0),
            Date(timeIntervalSince1970: 1_764_084_615),
            Date(timeIntervalSince1970: 1_795_564_800),
        ]
        for date in samples {
            XCTAssertEqual(
                PlayerDiagnosticsTimestampFormatter.iso8601UTCString(for: date),
                referenceFormatter.string(from: date)
            )
        }
    }

    func testPlayerDiagnosticsLogMaintenanceTrimsOnNewlineBoundaryAndExcludesBackup() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("player-diagnostics-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let logURL = tempDir.appendingPathComponent("player-diagnostics.log")
        let lines = (0..<60).map { index in
            String(format: "2026-11-25T15:00:%02dZ event=sample idx=%03d payload=diagnostics\n", index % 60, index)
        }
        try lines.joined().write(to: logURL, atomically: true, encoding: .utf8)

        XCTAssertFalse(
            PlayerDiagnosticsLogMaintenance.trimIfNeeded(
                at: logURL,
                maximumBytes: 100_000,
                retainedBytes: 1_000
            )
        )

        XCTAssertTrue(
            PlayerDiagnosticsLogMaintenance.trimIfNeeded(
                at: logURL,
                maximumBytes: 512,
                retainedBytes: 256
            )
        )

        let trimmedData = try Data(contentsOf: logURL)
        XCTAssertLessThanOrEqual(trimmedData.count, 256)
        let trimmedText = try XCTUnwrap(String(data: trimmedData, encoding: .utf8))
        XCTAssertTrue(trimmedText.hasPrefix("2026-11-25T15:00:"))
        XCTAssertTrue(trimmedText.hasSuffix("idx=059 payload=diagnostics\n"))
        let resourceValues = try logURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(resourceValues.isExcludedFromBackup, true)
    }

    func testZoomyTemporaryMediaMaintenanceRemovesExpiredAndOverQuotaFiles() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zoomy-media-test-\(UUID().uuidString)", isDirectory: true)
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
            in: tempDir,
            now: now,
            maximumAge: 24 * 3600,
            maximumFileCount: 2,
            maximumBytes: 10_000
        )

        XCTAssertEqual(removed, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: expiredURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldestValidURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recentAURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recentBURL.path))
    }

    func testCoalescedDiskPersistenceQueueCoalescesRapidWritesOffMainThreadAndPreservesFIFO() async {
        let persistence = CoalescedDiskPersistenceQueue(
            label: "cc.bili.tests.coalesced-persistence",
            delay: 0.25
        )
        let recorder = PersistenceTestRecorder()

        persistence.enqueueRead({
            let isMain = Thread.isMainThread
            return isMain
        }, completion: { isMain in
            recorder.recordRead(onMainThread: isMain)
        })

        for value in 1...5 {
            persistence.scheduleWrite {
                recorder.recordWrite(value: value, onMainThread: Thread.isMainThread)
            }
        }

        await persistence.waitForPendingOperations()
        let snapshot = recorder.snapshot()

        XCTAssertEqual(snapshot.events, ["read", "write:5"])
        XCTAssertEqual(snapshot.writeCount, 1)
        XCTAssertFalse(snapshot.ranOnMainThread)
    }

    @MainActor
    func testRefreshRateManagerUsesTrackingModeAndPausesAcrossAppLifecycle() {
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
            AccountMessagePayloadDecoder.date(timeText: "1764084615"),
            Date(timeIntervalSince1970: 1_764_084_615)
        )
        XCTAssertNotNil(AccountMessagePayloadDecoder.date(timeText: "2026-11-25T16:00:00Z"))
        XCTAssertNotNil(AccountMessagePayloadDecoder.date(timeText: "2026-11-25 12:34:56"))
        XCTAssertNotNil(AccountMessagePayloadDecoder.date(timeText: "2026-11-25 12:34"))
        XCTAssertNotNil(AccountMessagePayloadDecoder.date(timeText: "2026/11/25 12:34:56"))
        XCTAssertNil(AccountMessagePayloadDecoder.date(timeText: "not-a-date"))

        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let expectedHTTPDate = try XCTUnwrap(
            utcCalendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 16, minute: 0, second: 0))
        )
        XCTAssertEqual(
            RetryAfterHTTPDateParser.parse("Wed, 25 Nov 2026 16:00:00 GMT"),
            expectedHTTPDate
        )
        XCTAssertNil(RetryAfterHTTPDateParser.parse("invalid-http-date"))

        XCTAssertTrue(
            BiliURLSessionFactory.sharedRedirectResolutionSession
                === BiliURLSessionFactory.sharedRedirectResolutionSession
        )
        XCTAssertNil(BiliURLSessionFactory.sharedRedirectResolutionSession.configuration.urlCache)
    }

    func testPrecompiledRegexHelpersPreserveImageCacheIdentityHTMLAndLinkParsing() {
        let resizedCover = "https://i0.hdslb.com/bfs/archive/demo.jpg@480w_270h_75q.webp"
        XCTAssertEqual(
            resizedCover.biliImageCacheIdentityURLString(),
            "https://i0.hdslb.com/bfs/archive/demo.jpg#crop-178#src-480"
        )
        let boundedPreview = "https://i0.hdslb.com/bfs/archive/demo.jpg@1080w_1920h_0e.webp"
        XCTAssertEqual(
            boundedPreview.biliImageCacheIdentityURLString(),
            "https://i0.hdslb.com/bfs/archive/demo.jpg#fit@1080w_1920h_0e.webp"
        )
        let plainCover = "https://i0.hdslb.com/bfs/archive/demo.jpg"
        XCTAssertEqual(plainCover.biliImageCacheIdentityURLString(), plainCover)
        XCTAssertEqual(
            "https://i0.hdslb.com/bfs/archive/demo.jpg?imageView2/2/w/600/h/400".biliImageURLPixelBucket,
            640
        )

        XCTAssertEqual("纯文本标题".removingHTMLTags(), "纯文本标题")
        XCTAssertEqual("<em class=\"keyword\">测试</em>标题".removingHTMLTags(), "测试标题")

        XCTAssertTrue(BiliTextLinkExtractor.matches(in: "一条没有网址的普通评论").isEmpty)
        let extracted = BiliTextLinkExtractor.matches(in: "看看这个 https://b23.tv/abc123 挺不错")
        XCTAssertEqual(extracted.count, 1)
        XCTAssertEqual(extracted.first?.url.absoluteString, "https://b23.tv/abc123")
    }

    func testCacheableAPIResponseExcludesNonZeroBiliErrorCodes() throws {
        let ok = try JSONDecoder.bili.decode(
            BiliResponse<EmptyBiliPayload>.self,
            from: Data(#"{"code":0,"message":"0","data":{}}"#.utf8)
        )
        let error = try JSONDecoder.bili.decode(
            BiliResponse<EmptyBiliPayload>.self,
            from: Data(#"{"code":-500,"message":"暂不可用"}"#.utf8)
        )
        XCTAssertTrue(ok.shouldCacheResponseData)
        XCTAssertFalse(error.shouldCacheResponseData)
    }

    private func makeUserDefaults() -> UserDefaults {
        let suiteName = "cc.bili.tests.resource-loading.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
        return defaults
    }
}

private actor RequestCounter {
    private var count = 0

    func increment() {
        count += 1
    }

    var value: Int { count }
}

private actor CoalescerProbe {
    private(set) var started = false
    private(set) var cancelled = false
    private var handle: BiliNetworkTaskPriorityHandle?

    func recordStart(handle: BiliNetworkTaskPriorityHandle) {
        started = true
        self.handle = handle
    }

    func markCancelled() {
        cancelled = true
    }

    func currentPriority() -> Float? {
        handle?.currentPriority
    }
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
