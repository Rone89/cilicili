import Combine
import Foundation
import QuartzCore
import UIKit
import XCTest
import os

@testable import bili

@MainActor final class P2RuntimeDeduplicationTests: XCTestCase {
    // MARK: - 1. Danmaku clustering full-pass vs tail-append parity

    func testDanmakuClusteringFullPassAndTailAppendShareExactRules() {
        let items = [
            DanmakuItem(id: "s1", time: 1.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "哈哈哈"),
            DanmakuItem(id: "s2", time: 1.5, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "哈哈哈哈！"),
            DanmakuItem(id: "self", time: 1.6, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "哈哈哈", isSelfSent: true),
            DanmakuItem(id: "blank", time: 1.7, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "   "),
            DanmakuItem(id: "top", time: 1.8, mode: 5, fontSize: 25, color: 0xFFFFFF, text: "哈哈哈"),
            DanmakuItem(id: "bot", time: 1.9, mode: 4, fontSize: 25, color: 0xFFFFFF, text: "哈哈哈"),
            DanmakuItem(id: "s3", time: 2.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "哈哈哈哈哈哈"),
            DanmakuItem(id: "top2", time: 2.4, mode: 5, fontSize: 25, color: 0xFFFFFF, text: "哈哈哈哈"),
            DanmakuItem(id: "s4", time: 10.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "哈哈哈"),
            DanmakuItem(id: "s5", time: 10.4, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "  哈哈哈  "),
        ]

        let full = DanmakuDuplicateMerger.merge(items, windowSeconds: 3.0)
        var incremental = DanmakuDuplicateMerger.merge(Array(items[0..<4]), windowSeconds: 3.0)
        incremental = DanmakuDuplicateMerger.mergeAppendingTail(
            existingMerged: incremental, tail: items[4..<7], windowSeconds: 3.0)
        incremental = DanmakuDuplicateMerger.mergeAppendingTail(
            existingMerged: incremental, tail: items[7..<10], windowSeconds: 3.0)

        XCTAssertEqual(incremental.map(\.id), full.map(\.id))
        XCTAssertEqual(incremental.map(\.mergedCount), full.map(\.mergedCount))
        XCTAssertEqual(full.first { $0.id == "s1" }?.mergedCount, 3)
        XCTAssertEqual(full.first { $0.id == "self" }?.mergedCount, 1)
        XCTAssertEqual(full.first { $0.id == "blank" }?.mergedCount, 1)
        XCTAssertEqual(full.first { $0.id == "top" }?.mergedCount, 2)
        XCTAssertEqual(full.first { $0.id == "bot" }?.mergedCount, 1)
        XCTAssertEqual(full.first { $0.id == "s4" }?.mergedCount, 2)
    }

    // MARK: - 2. DeferredSnapshotCoalescer coalesce / defer / flush / cancel

    func testDeferredSnapshotCoalescerCoalescesDefersAndFlushes() async {
        let subject = PassthroughSubject<Void, Never>()
        var currentValue = 0
        var published: [Int] = []
        var deferredCount = 0
        var flushCount = 0

        let coalescer = DeferredSnapshotCoalescer<Int>(
            initialSnapshot: 0,
            changePublisher: subject.eraseToAnyPublisher(),
            makeSnapshot: { currentValue },
            onPublish: { published.append($0) },
            onDeferred: { deferredCount += 1 },
            onFlush: { flushCount += 1 }
        )

        // Multiple synchronous changes coalesce into one publish on the next turn.
        currentValue = 1
        subject.send(())
        currentValue = 2
        subject.send(())
        currentValue = 3
        subject.send(())
        XCTAssertNotNil(coalescer.publishTask)
        await coalescer.publishTask?.value
        XCTAssertEqual(published, [3])
        XCTAssertEqual(deferredCount, 0)
        XCTAssertEqual(flushCount, 0)

        // Deferring suppresses publishes and reports onDeferred once.
        coalescer.setUpdatesDeferred(true)
        currentValue = 4
        subject.send(())
        currentValue = 5
        subject.send(())
        XCTAssertNil(coalescer.publishTask)
        XCTAssertEqual(published, [3])
        XCTAssertEqual(deferredCount, 1)
        XCTAssertEqual(flushCount, 0)

        // Resuming flushes the latest snapshot synchronously and emits onFlush once.
        coalescer.setUpdatesDeferred(false)
        XCTAssertEqual(published, [3, 5])
        XCTAssertEqual(flushCount, 1)

        // Deferring then resuming with no effective change skips onPublish and onFlush.
        coalescer.setUpdatesDeferred(true)
        currentValue = 5
        subject.send(())
        coalescer.setUpdatesDeferred(false)
        XCTAssertEqual(published, [3, 5])
        XCTAssertEqual(deferredCount, 2)
        XCTAssertEqual(flushCount, 1)
    }

    func testDeferredSnapshotCoalescerCancelsPendingTaskOnDeinit() async {
        let subject = PassthroughSubject<Void, Never>()
        var published: [Int] = []
        var value = 0
        var weakTaskRef: Task<Void, Never>?

        do {
            let coalescer = DeferredSnapshotCoalescer<Int>(
                initialSnapshot: 0,
                changePublisher: subject.eraseToAnyPublisher(),
                makeSnapshot: { value },
                onPublish: { published.append($0) }
            )
            value = 42
            subject.send(())
            weakTaskRef = coalescer.publishTask
            XCTAssertNotNil(weakTaskRef)
        }

        XCTAssertTrue(weakTaskRef?.isCancelled ?? false)
        await weakTaskRef?.value
        XCTAssertTrue(published.isEmpty)
    }

    // MARK: - 3. RemoteImageDecodePool shared decode helper

    func testRemoteImageDecodePoolPerformDecodeParityAndCancellation() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format)
        let image = renderer.image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let pngData = try XCTUnwrap(image.pngData())
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("p2b-decode-\(UUID().uuidString).png")
        try pngData.write(to: tempURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let memoryDecoded = await RemoteImageDecodePool.decode(
            data: pngData, scale: 1, targetPixelSize: 8, priority: .visible)
        let diskDecoded = await RemoteImageDecodePool.readAndDecodeFromDisk(
            fileURL: tempURL, scale: 1, targetPixelSize: 8, priority: .visible)
        let providerDecoded = await RemoteImageDecodePool.performDecode(
            scale: 1, targetPixelSize: 8, priority: .prefetch
        ) { pngData }

        XCTAssertNotNil(memoryDecoded)
        XCTAssertNotNil(diskDecoded)
        XCTAssertNotNil(providerDecoded)
        XCTAssertEqual(memoryDecoded?.sourcePixelSize, CGSize(width: 8, height: 8))
        XCTAssertEqual(diskDecoded?.sourcePixelSize, memoryDecoded?.sourcePixelSize)
        XCTAssertEqual(providerDecoded?.sourcePixelSize, memoryDecoded?.sourcePixelSize)

        let emptyResult = await RemoteImageDecodePool.performDecode(
            scale: 1, targetPixelSize: 8, priority: .prefetch
        ) { Data() }
        XCTAssertNil(emptyResult)

        let nilResult = await RemoteImageDecodePool.performDecode(
            scale: 1, targetPixelSize: 8, priority: .prefetch
        ) { nil }
        XCTAssertNil(nilResult)

        let providerCalled = OSAllocatedUnfairLock(initialState: false)
        let cancelledTask = Task {
            await RemoteImageDecodePool.performDecode(
                scale: 1, targetPixelSize: 8, priority: .visible
            ) {
                providerCalled.withLock { $0 = true }
                return pngData
            }
        }
        cancelledTask.cancel()
        let cancelledResult = await cancelledTask.value
        XCTAssertNil(cancelledResult)
        XCTAssertFalse(providerCalled.withLock { $0 })
    }

    // MARK: - 4. LiveHLSLocalPrefetchProxy shared rewrite & prefetch helper

    func testLiveHLSProxyRewritePlaylistAndSchedulePrefetchMatchesWarmAndFreshPaths() async throws {
        let playlistURL = URL(string: "https://p2b-live.example.com/live/index.m3u8")!
        let initURL = URL(string: "https://p2b-live.example.com/live/init.mp4")!
        let seg1URL = URL(string: "https://p2b-live.example.com/live/seg1.m4s")!
        let seg2URL = URL(string: "https://p2b-live.example.com/live/seg2.m4s")!
        let seg3URL = URL(string: "https://p2b-live.example.com/live/seg3.m4s")!
        let playlistText = """
            #EXTM3U
            #EXT-X-VERSION:7
            #EXT-X-TARGETDURATION:2
            #EXT-X-MEDIA-SEQUENCE:1
            #EXT-X-MAP:URI="init.mp4"
            #EXTINF:2.0,
            seg1.m4s
            #EXTINF:2.0,
            seg2.m4s
            #EXTINF:2.0,
            seg3.m4s
            """
        let fetcher = CountingStubLiveHLSFetcher(responses: [
            initURL: LiveHLSUpstreamResponse(data: Data("init".utf8), finalURL: initURL, statusCode: 200, contentType: "video/mp4"),
            seg1URL: LiveHLSUpstreamResponse(data: Data("s1".utf8), finalURL: seg1URL, statusCode: 200, contentType: "video/mp4"),
            seg2URL: LiveHLSUpstreamResponse(data: Data("s2".utf8), finalURL: seg2URL, statusCode: 200, contentType: "video/mp4"),
            seg3URL: LiveHLSUpstreamResponse(data: Data("s3".utf8), finalURL: seg3URL, statusCode: 200, contentType: "video/mp4"),
        ])

        let proxy = try LiveHLSLocalPrefetchProxy(
            primaryURL: playlistURL, fallbackURLs: [], headers: [:], metricsID: "p2b-rewrite-test", fetcher: fetcher)
        defer { proxy.stop() }

        let firstBody = await proxy.rewritePlaylistAndSchedulePrefetch(
            playlistText: playlistText, resolvedPlaylistURL: playlistURL,
            maxPrefetchMediaSegments: 2, prefetchSegmentTimeout: 2.0)
        let secondBody = await proxy.rewritePlaylistAndSchedulePrefetch(
            playlistText: playlistText, resolvedPlaylistURL: playlistURL,
            maxPrefetchMediaSegments: 2, prefetchSegmentTimeout: 2.0)
        try await Task.sleep(for: .milliseconds(80))

        let firstText = try XCTUnwrap(String(data: firstBody, encoding: .utf8))
        let secondText = try XCTUnwrap(String(data: secondBody, encoding: .utf8))
        XCTAssertEqual(firstText, secondText, "Repeated rewrites must reuse registered routes deterministically")
        XCTAssertTrue(firstText.contains("#EXT-X-MAP:URI=\"/init/"))
        XCTAssertEqual(firstText.components(separatedBy: .newlines).filter { $0.hasPrefix("/seg/") }.count, 3)

        XCTAssertEqual(fetcher.fetchCount(for: initURL), 1)
        XCTAssertEqual(fetcher.fetchCount(for: seg1URL), 0)
        XCTAssertEqual(fetcher.fetchCount(for: seg2URL), 1)
        XCTAssertEqual(fetcher.fetchCount(for: seg3URL), 1)
    }

    // MARK: - 5. HLSRemoteRangeStreamer shared watchdog helper

    func testHLSWatchdogHelperTriggersStallAndSlowdownOnce() async {
        // Stall trigger fires exactly once.
        let stallState = HLSRemoteRangeStreamer.LegWatchdogState(startedAt: CACurrentMediaTime() - 1.0)
        let stallTriggerCount = OSAllocatedUnfairLock(initialState: 0)
        let stallTask = HLSRemoteRangeStreamer.makeLegWatchdogTask(
            watchdogState: stallState,
            stallTimeout: 0.05,
            checkIntervalNanoseconds: 10_000_000,
            onTrigger: { stallTriggerCount.withLock { $0 += 1 } }
        )
        await stallTask.value
        XCTAssertEqual(stallTriggerCount.withLock { $0 }, 1)
        XCTAssertEqual(stallState.currentTrigger(), .stall(0.05))

        // Slowdown trigger fires when slowdownContext detects under-pace delivery on fast Wi-Fi.
        let paceMeter = HLSTransferPaceMeter()
        paceMeter.recordTransfer(bytes: 4_000_000, elapsedMilliseconds: 1_000)
        let now = CACurrentMediaTime()
        let slowdownState = HLSRemoteRangeStreamer.LegWatchdogState(startedAt: now)
        slowdownState.recordBytes(1_000, at: now)
        let slowdownTriggerCount = OSAllocatedUnfairLock(initialState: 0)
        let wifiEnv = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let slowdownTask = HLSRemoteRangeStreamer.makeLegWatchdogTask(
            watchdogState: slowdownState,
            stallTimeout: 30.0,
            checkIntervalNanoseconds: 10_000_000,
            slowdownContext: HLSRemoteRangeStreamer.WatchdogSlowdownContext(
                rangeLength: 2_000_000,
                legStartedAt: now - 1.0,
                snapshot: .startupDefault,
                environment: wifiEnv,
                paceMeter: paceMeter),
            onTrigger: { slowdownTriggerCount.withLock { $0 += 1 } }
        )
        await slowdownTask.value
        XCTAssertEqual(slowdownTriggerCount.withLock { $0 }, 1)
        XCTAssertEqual(slowdownState.currentTrigger(), .slowdown)
    }
}

private nonisolated final class CountingStubLiveHLSFetcher: LiveHLSUpstreamFetcher, @unchecked Sendable {
    private let responses: [URL: LiveHLSUpstreamResponse]
    private let counts = OSAllocatedUnfairLock<[URL: Int]>(initialState: [:])

    init(responses: [URL: LiveHLSUpstreamResponse]) {
        self.responses = responses
    }

    func fetch(url: URL, headers _: [String: String], timeout _: TimeInterval) async throws -> LiveHLSUpstreamResponse {
        counts.withLock { $0[url, default: 0] += 1 }
        guard let response = responses[url] else { throw URLError(.badServerResponse) }
        return response
    }

    func fetchCount(for url: URL) -> Int {
        counts.withLock { $0[url, default: 0] }
    }
}
