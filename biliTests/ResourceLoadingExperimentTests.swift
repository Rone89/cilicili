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
