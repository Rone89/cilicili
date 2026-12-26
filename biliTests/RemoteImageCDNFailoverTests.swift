import UIKit
import XCTest
import os

@testable import bili

final class RemoteImageCDNFailoverTests: XCTestCase {
    private var previousDiagnosticsEnabled = false
    override func setUp() {
        super.setUp()
        previousDiagnosticsEnabled = RemoteImageDiagnosticsRuntime.shared.isEnabled
        RemoteImageDiagnosticsRuntime.shared.setEnabled(true)
    }
    override func tearDown() {
        RemoteImageDiagnosticsRuntime.shared.setEnabled(previousDiagnosticsEnabled)
        super.tearDown()
    }
    func testEligibleImageURLAddsInterchangeableCDNHosts() throws {
        let memory = RemoteImageCDNHealthMemory()
        let url = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/archive/example.jpg?imageView2/1/w/640"))
        let candidates = memory.orderedCandidates(for: [url])
        XCTAssertEqual(candidates.compactMap(\.host), ["i0.hdslb.com", "i1.hdslb.com", "i2.hdslb.com"])
        XCTAssertTrue(candidates.allSatisfy { $0.path == url.path && $0.query == url.query })
    }
    func testThirdPartyImageURLIsNeverRewritten() throws {
        let memory = RemoteImageCDNHealthMemory()
        let url = try XCTUnwrap(URL(string: "https://images.example.com/avatar.jpg"))
        let candidates = memory.orderedCandidates(for: [url])
        XCTAssertEqual(candidates, [url])
    }
    func testTransientFailureDemotesHostAfterThresholdUntilTTLExpires() throws {
        let memory = RemoteImageCDNHealthMemory(failureTTL: 30, failureThreshold: 2)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let url = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/archive/example.jpg"))
        // Single transient hiccup must not immediately demote the whole CDN host.
        memory.recordTransientFailure(for: url, now: now)
        let afterSingleFailure = memory.orderedCandidates(for: [url], now: now.addingTimeInterval(1))
        XCTAssertEqual(afterSingleFailure.first?.host, "i0.hdslb.com")
        // Second transient failure within the window demotes the host for failureTTL.
        memory.recordTransientFailure(for: url, now: now.addingTimeInterval(2))
        let duringTTL = memory.orderedCandidates(for: [url], now: now.addingTimeInterval(15))
        let afterTTL = memory.orderedCandidates(for: [url], now: now.addingTimeInterval(33))
        XCTAssertEqual(duringTTL.compactMap(\.host), ["i1.hdslb.com", "i2.hdslb.com", "i0.hdslb.com"])
        XCTAssertEqual(afterTTL.first?.host, "i0.hdslb.com")
    }
    func testSuccessRestoresOriginalHostImmediately() throws {
        let memory = RemoteImageCDNHealthMemory(failureTTL: 30, failureThreshold: 2)
        let url = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/archive/example.jpg"))
        memory.recordTransientFailure(for: url)
        memory.recordTransientFailure(for: url)
        memory.recordSuccess(for: url)
        let candidates = memory.orderedCandidates(for: [url])
        XCTAssertEqual(candidates.first?.host, "i0.hdslb.com")
    }
    func testOnlyTransientFailuresDemoteImageCDNHost() {
        XCTAssertTrue(RemoteImageCDNFailoverPolicy.shouldDemote(statusCode: 503))
        XCTAssertFalse(RemoteImageCDNFailoverPolicy.shouldDemote(statusCode: 404))
        XCTAssertTrue(RemoteImageCDNFailoverPolicy.shouldDemote(error: URLError(.timedOut)))
        XCTAssertFalse(RemoteImageCDNFailoverPolicy.shouldDemote(error: URLError(.notConnectedToInternet)))
        XCTAssertFalse(RemoteImageCDNFailoverPolicy.shouldDemote(error: URLError(.cancelled)))
        XCTAssertEqual(BiliNetworkRetryPolicy.imageFailover.attempts, 1)
        XCTAssertEqual(BiliNetworkRetryPolicy.image.attempts, 2)
    }
    func testDiagnosticsCountsRequestsFailuresAndAutomaticSwitches() throws {
        let memory = RemoteImageCDNHealthMemory(failureTTL: 30, failureThreshold: 1)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let originalURL = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/archive/example.jpg"))
        let switchedURL = try XCTUnwrap(URL(string: "https://i1.hdslb.com/bfs/archive/example.jpg"))
        memory.recordRequest(for: originalURL, originalURL: originalURL)
        memory.recordSuccess(for: originalURL)
        memory.recordRequest(for: switchedURL, originalURL: originalURL)
        memory.recordTransientFailure(for: switchedURL, now: now)
        let diagnostics = memory.diagnostics(now: now)
        let originalNode = try XCTUnwrap(diagnostics.hosts.first { $0.host == "i0.hdslb.com" })
        let switchedNode = try XCTUnwrap(diagnostics.hosts.first { $0.host == "i1.hdslb.com" })
        XCTAssertEqual(diagnostics.requestCount, 2)
        XCTAssertEqual(diagnostics.successCount, 1)
        XCTAssertEqual(diagnostics.transientFailureCount, 1)
        XCTAssertEqual(diagnostics.automaticSwitchCount, 1)
        XCTAssertEqual(originalNode.requestCount, 1)
        XCTAssertEqual(originalNode.successCount, 1)
        XCTAssertEqual(switchedNode.requestCount, 1)
        XCTAssertEqual(switchedNode.transientFailureCount, 1)
        XCTAssertEqual(diagnostics.degradedHosts.map(\.host), ["i1.hdslb.com"])
    }
    func testDiagnosticsIgnoreThirdPartyImages() throws {
        let memory = RemoteImageCDNHealthMemory()
        let url = try XCTUnwrap(URL(string: "https://images.example.com/avatar.jpg"))
        memory.recordRequest(for: url, originalURL: url)
        memory.recordSuccess(for: url)
        memory.recordTransientFailure(for: url)
        let diagnostics = memory.diagnostics()
        XCTAssertEqual(diagnostics.requestCount, 0)
        XCTAssertEqual(diagnostics.successCount, 0)
        XCTAssertEqual(diagnostics.transientFailureCount, 0)
        XCTAssertEqual(diagnostics.automaticSwitchCount, 0)
    }
    func testResetDiagnosticsKeepsActiveNodeDemotion() throws {
        let memory = RemoteImageCDNHealthMemory(failureTTL: 30, failureThreshold: 1)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let url = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/archive/example.jpg"))
        memory.recordRequest(for: url, originalURL: url)
        memory.recordTransientFailure(for: url, now: now)
        memory.resetDiagnostics()
        let afterDiagnosticReset = memory.diagnostics(now: now)
        XCTAssertEqual(afterDiagnosticReset.requestCount, 0)
        XCTAssertEqual(afterDiagnosticReset.transientFailureCount, 0)
        XCTAssertEqual(afterDiagnosticReset.degradedHosts.map(\.host), ["i0.hdslb.com"])
        memory.reset()
        XCTAssertTrue(memory.diagnostics(now: now).degradedHosts.isEmpty)
    }
    func testDiagnosticsCopyTextIncludesAggregatesWithoutImageURLs() {
        let cache = RemoteImageCacheStatistics(
            memoryEntryCount: 12, inFlightCount: 2, memoryCostLimit: 64 * 1024 * 1024, diskUsage: 2 * 1024 * 1024,
            diskCapacity: 256 * 1024 * 1024, hits: 80, misses: 20, stores: 16, evictions: 3, inFlightReuseCount: 9,
            loadTaskCount: 21)
        let displayCache = RemoteImageDisplayCacheStatistics(hits: 12, misses: 8)
        let scroll = RemoteImageScrollLoadSuppressionStatistics(
            visibleBypassCount: 7, deferredPrefetchCount: 4, activeScopeCount: 1)
        let cdn = RemoteImageCDNDiagnosticsSnapshot(
            requestCount: 100, successCount: 98, transientFailureCount: 2, httpFailureCount: 0, decodeFailureCount: 0,
            otherFailureCount: 0, cancellationCount: 0, automaticSwitchCount: 1,
            hosts: [
                RemoteImageCDNHostDiagnostics(
                    host: "i0.hdslb.com", requestCount: 50, successCount: 49, transientFailureCount: 1,
                    httpFailureCount: 0, decodeFailureCount: 0, otherFailureCount: 0, cancellationCount: 0),
                RemoteImageCDNHostDiagnostics(
                    host: "i1.hdslb.com", requestCount: 50, successCount: 49, transientFailureCount: 1,
                    httpFailureCount: 0, decodeFailureCount: 0, otherFailureCount: 0, cancellationCount: 0),
            ], degradedHosts: [RemoteImageCDNDegradedHost(host: "i1.hdslb.com", remainingTime: 42)])
        let text = RemoteImageDiagnosticsTextFormatter.makeText(
            cache: cache, displayCache: displayCache, scroll: scroll, cdn: cdn, isDiagnosticsEnabled: true,
            version: "1.0.14", build: "48", generatedAt: "2026-07-18 12:00")
        XCTAssertTrue(text.contains("version: 1.0.14 (48)"))
        XCTAssertTrue(text.contains("图片加载诊断: 已开启"))
        XCTAssertTrue(text.contains("显示内存缓存"))
        XCTAssertTrue(text.contains("复用进行中加载: 9"))
        XCTAssertTrue(text.contains("新建图片加载任务: 21"))
        XCTAssertTrue(text.contains("滚动中可见请求放行: 7"))
        XCTAssertTrue(text.contains("滚动中后台预取延后: 4"))
        XCTAssertTrue(text.contains("快速滚动负载抑制: 已启用"))
        XCTAssertTrue(text.contains("自动切换: 已启用"))
        XCTAssertTrue(text.contains("i0.hdslb.com: 请求 50 · 成功 49 · 瞬时失败 1 · HTTP失败 0 · 解码失败 0 · 其他失败 0 · 取消 0"))
        XCTAssertTrue(text.contains("i1.hdslb.com: 剩余 42 秒"))
        XCTAssertFalse(text.contains("https://"))
        XCTAssertFalse(text.contains("example.jpg"))
    }
    @MainActor func testDisplayCacheDiagnosticsCountLoadLookups() {
        let cache = RemoteImageDisplayMemoryCache.shared
        cache.clear()
        cache.resetDiagnostics()
        XCTAssertNil(cache.imageForLoad(for: "missing"))
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
        cache.store(image, for: "cached")
        XCTAssertNotNil(cache.imageForLoad(for: "cached"))
        let statistics = cache.statistics()
        XCTAssertEqual(statistics.hits, 1)
        XCTAssertEqual(statistics.misses, 1)
        cache.clear()
        cache.resetDiagnostics()
    }
    func testRemoteImageCDNHealthMemoryConcurrentReadWriteMatchesTotals() async throws {
        let memory = RemoteImageCDNHealthMemory(failureTTL: 30, failureThreshold: 2)
        let originalURL = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/archive/concurrent.jpg"))
        let switchedURL = try XCTUnwrap(URL(string: "https://i1.hdslb.com/bfs/archive/concurrent.jpg"))
        let workers = 20
        let iterationsPerWorker = 50
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<workers {
                group.addTask {
                    let now = Date()
                    for step in 0..<iterationsPerWorker {
                        let target = step.isMultiple(of: 2) ? originalURL : switchedURL
                        memory.recordRequest(for: target, originalURL: originalURL)
                        memory.recordSuccess(for: target)
                        memory.recordTransientFailure(for: target, now: now)
                        memory.recordHTTPFailure(for: target)
                        memory.recordDecodeFailure(for: target)
                        memory.recordOtherFailure(for: target)
                        memory.recordCancellation(for: target)
                        let candidates = memory.orderedCandidates(for: [originalURL], now: now)
                        XCTAssertEqual(candidates.count, 3)
                        _ = memory.diagnostics(now: now)
                    }
                }
            }
        }
        let expected = workers * iterationsPerWorker
        let snapshot = memory.diagnostics()
        XCTAssertEqual(snapshot.requestCount, expected)
        XCTAssertEqual(snapshot.successCount, expected)
        XCTAssertEqual(snapshot.transientFailureCount, expected)
        XCTAssertEqual(snapshot.httpFailureCount, expected)
        XCTAssertEqual(snapshot.decodeFailureCount, expected)
        XCTAssertEqual(snapshot.otherFailureCount, expected)
        XCTAssertEqual(snapshot.cancellationCount, expected)
        XCTAssertEqual(snapshot.automaticSwitchCount, expected / 2)
        XCTAssertEqual(snapshot.hosts.reduce(0) { $0 + $1.requestCount }, expected)
    }
    func testForcedReloadRetainsOriginalWaiterAndSharesConcurrentReloads() async throws {
        let url = try XCTUnwrap(URL(string: "https://fixture.invalid/overlap.png"))
        let png = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).pngData { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        let delivery = DispatchQueue(label: "test.image.delivery")
        delivery.suspend()
        StubDelayedImageURLProtocol.setPayload(png, delivery: delivery)
        defer { StubDelayedImageURLProtocol.setPayload(Data()) }
        let cache = RemoteImageCache(sessionFactory: {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.protocolClasses = [StubDelayedImageURLProtocol.self]
            return URLSession(configuration: configuration)
        })
        let completed = expectation(description: "All callers receive the refreshed image")
        completed.expectedFulfillmentCount = 3
        func load(_ policy: RemoteImageCachePolicy) {
            Task {
                let image = await cache.load(url: url, scale: 1, cachePolicy: policy)
                XCTAssertNotNil(image)
                completed.fulfill()
            }
        }
        load(.standard)
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while await cache.statistics().loadTaskCount == 0, ContinuousClock.now < deadline { await Task.yield() }
        load(.reloadIgnoringLocalCacheData)
        load(.reloadIgnoringLocalCacheData)
        var stats = await cache.statistics()
        while stats.loadTaskCount + stats.inFlightReuseCount < 3, ContinuousClock.now < deadline {
            await Task.yield()
            stats = await cache.statistics()
        }
        delivery.resume()
        XCTAssertEqual(stats.loadTaskCount, 2)
        XCTAssertEqual(stats.inFlightReuseCount, 1)
        await fulfillment(of: [completed], timeout: 3)
        let final = await cache.statistics()
        XCTAssertEqual(final.inFlightCount, 0)
    }

    func testConcurrentLoadsPrefetchCancellationsAndPathChangeRefreshStayActorIsolated() async throws {
        let pngData = try XCTUnwrap(
            UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).pngData { context in
                UIColor.systemPink.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
            })
        StubDelayedImageURLProtocol.setPayload(pngData)
        defer { StubDelayedImageURLProtocol.setPayload(Data()) }
        let cache = RemoteImageCache(sessionFactory: {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.protocolClasses = [StubDelayedImageURLProtocol.self]
            return URLSession(configuration: configuration)
        })
        let totalWaves = 6
        for wave in 0..<totalWaves {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for index in 0..<36 {
                    let sharedBucket = index % 4
                    let url = try XCTUnwrap(
                        URL(string: "https://i0.hdslb.com/bfs/archive/stress-\(wave)-\(sharedBucket)-\(index % 9).jpg"))
                    if index % 9 == 0 {
                        group.addTask { await cache.refreshNetworkSessionForPathChange() }
                    } else if index % 9 == 1 {
                        group.addTask { await cache.clearMemoryCache(cancelInFlight: true) }
                    } else if index % 6 == 2 {
                        let source = RemoteImageSource(
                            url: url,
                            fallbackURL: try XCTUnwrap(
                                URL(
                                    string:
                                        "https://i1.hdslb.com/bfs/archive/stress-\(wave)-\(sharedBucket)-\(index % 9).jpg"
                                )))
                        group.addTask {
                            await cache.prefetch([source], scale: 2, targetPixelSize: 120, maximumConcurrentLoads: 4)
                        }
                    } else if index % 5 == 3 {
                        group.addTask {
                            let child = Task {
                                _ = await cache.load(
                                    url: url, scale: 2, targetPixelSize: 120, cachePolicy: .standard,
                                    priority: index.isMultiple(of: 2) ? .visible : .prefetch)
                            }
                            try? await Task.sleep(for: .milliseconds(index % 3))
                            child.cancel()
                            await child.value
                        }
                    } else {
                        group.addTask {
                            _ = await cache.load(
                                url: url, scale: 2, targetPixelSize: 120, cachePolicy: .standard,
                                priority: index.isMultiple(of: 2) ? .visible : .prefetch)
                        }
                    }
                }
                try await group.waitForAll()
            }
        }
        let statistics = await cache.statistics()
        XCTAssertEqual(statistics.inFlightCount, 0)
        let verifyURL = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/archive/stress-verify-final.jpg"))
        let loaded = await cache.load(
            url: verifyURL, scale: 2, targetPixelSize: 120, cachePolicy: .reloadIgnoringLocalCacheData,
            priority: .visible)
        XCTAssertNotNil(loaded)
        await cache.clearMemoryCache(cancelInFlight: true)
    }
}

private final class StubDelayedImageURLProtocol: URLProtocol, @unchecked Sendable {
    private static let fixture = OSAllocatedUnfairLock(
        initialState: (payload: Data(), delivery: DispatchQueue.global(qos: .userInitiated)))
    private let stateLock = NSLock()
    private var workItem: DispatchWorkItem?
    private var isStopped = false
    static func setPayload(_ data: Data, delivery: DispatchQueue = .global(qos: .userInitiated)) {
        fixture.withLock { $0 = (data, delivery) }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (payload, delivery) = Self.fixture.withLock { $0 }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let stopped = self.isStopped
            self.stateLock.unlock()
            guard !stopped, let url = self.request.url else { return }
            guard
                let response = HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "image/png", "Content-Length": "\(payload.count)"])
            else {
                self.client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !payload.isEmpty { self.client?.urlProtocol(self, didLoad: payload) }
            self.client?.urlProtocolDidFinishLoading(self)
        }
        stateLock.lock()
        workItem = item
        let stopped = isStopped
        stateLock.unlock()
        guard !stopped else { return }
        delivery.asyncAfter(deadline: .now() + .milliseconds(2), execute: item)
    }
    override func stopLoading() {
        stateLock.lock()
        isStopped = true
        let pending = workItem
        workItem = nil
        stateLock.unlock()
        pending?.cancel()
    }
}
