import Foundation
import UIKit
import XCTest
import os

@testable import bili

private final class PhaseFourPreconnectURLProtocol: URLProtocol {
    private static let lock = OSAllocatedUnfairLock(initialState: [(method: String, url: URL, assumesH3: Bool)]())
    static func reset() { lock.withLock { $0.removeAll() } }
    static func recordedRequests() -> [(method: String, url: URL, assumesH3: Bool)] { lock.withLock { $0 } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if let url = request.url {
            Self.lock.withLock {
                $0.append((request.httpMethod ?? "GET", url, request.assumesHTTP3Capable))
            }
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/3", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class PhaseFourDeepAccelerationTests: XCTestCase {
    override func tearDown() {
        PhaseFourPreconnectURLProtocol.reset()
        super.tearDown()
    }

    func testNetworkPreconnectCoordinatorDeduplicatesOriginsHonorsCooldownAndUsesHTTP3Head() async throws {
        PhaseFourPreconnectURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PhaseFourPreconnectURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let coordinator = BiliNetworkPreconnectCoordinator(cooldown: 60)
        let img1 = try XCTUnwrap(URL(string: "https://i0.hdslb.com/a.ico"))
        let img2 = try XCTUnwrap(URL(string: "https://i0.hdslb.com/b.ico"))
        let api1 = try XCTUnwrap(URL(string: "https://api.bilibili.com/"))

        let firstCount = await coordinator.preconnect(urls: [img1, img2, api1], using: session, assumesHTTP3: true)
        XCTAssertEqual(firstCount, 2)

        let recordedAfterFirst = PhaseFourPreconnectURLProtocol.recordedRequests()
        XCTAssertEqual(recordedAfterFirst.count, 2)
        XCTAssertTrue(recordedAfterFirst.allSatisfy { $0.method == "HEAD" && $0.assumesH3 })

        // Immediate repeat within cooldown sends 0 requests.
        let secondCount = await coordinator.preconnect(urls: [img1, api1], using: session, assumesHTTP3: true)
        XCTAssertEqual(secondCount, 0)
        XCTAssertEqual(PhaseFourPreconnectURLProtocol.recordedRequests().count, 2)

        // Reset clears cooldown and allows immediate reconnect.
        await coordinator.reset()
        let thirdCount = await coordinator.preconnect(urls: [api1], using: session, assumesHTTP3: true)
        XCTAssertEqual(thirdCount, 1)
        XCTAssertEqual(PhaseFourPreconnectURLProtocol.recordedRequests().count, 3)
    }

    func testDecodedMemoryStoreReusesCompatibleSizesWithoutUpscalingOrViewerDowngrade() throws {
        let store = RemoteImageDecodedMemoryStore()
        let coverI0 = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/archive/phase4_cover_test.jpg@480w_270h_1c.avif"))
        let coverI2 = try XCTUnwrap(URL(string: "https://i2.hdslb.com/bfs/archive/phase4_cover_test.jpg@420w_236h_1c.avif"))
        let avatarURL = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/face/phase4_avatar_test.jpg@96w_96h_1c.avif"))

        let coverImage = makeSolidImage(size: CGSize(width: 48, height: 27), color: .systemBlue)
        let coverKey = RemoteImageDecodedMemoryStore.cacheKeyString(
            for: coverI0, scale: 1, targetPixelSize: 480, decodePolicy: .standard)
        store.store(
            coverImage, forCacheKey: coverKey,
            identity: coverI0.absoluteString.biliImageCacheIdentityURLString(),
            sourcePixelSize: CGSize(width: 480, height: 270))

        // Compatible sizes hit synchronously across converged i0/i2 hosts.
        XCTAssertNotNil(store.image(for: coverI2, scale: 1, targetPixelSize: 420, decodePolicy: .standard))
        XCTAssertNotNil(store.image(for: coverI2, scale: 1, targetPixelSize: 512, decodePolicy: .standard))

        // High-quality viewer policy never relaxes exact size matching.
        XCTAssertNil(store.image(for: coverI2, scale: 1, targetPixelSize: 420, decodePolicy: .highQualityViewer))

        // Small 96px avatar never upscales into a 720px full-width banner.
        let avatarImage = makeSolidImage(size: CGSize(width: 16, height: 16), color: .systemPink)
        let avatarKey = RemoteImageDecodedMemoryStore.cacheKeyString(
            for: avatarURL, scale: 1, targetPixelSize: 96, decodePolicy: .standard)
        store.store(
            avatarImage, forCacheKey: avatarKey,
            identity: avatarURL.absoluteString.biliImageCacheIdentityURLString(),
            sourcePixelSize: CGSize(width: 96, height: 96))
        XCTAssertNotNil(store.image(for: avatarURL, scale: 1, targetPixelSize: 64, decodePolicy: .standard))
        XCTAssertNil(store.image(for: avatarURL, scale: 1, targetPixelSize: 720, decodePolicy: .standard))
    }

    @MainActor func testEmoteImageStoreSyncHitsSharedDecodedMemoryAndOptimizesURLs() throws {
        BiliEmoteImageStore.shared.clear()
        let rawEmoteURL = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/emote/phase4_doge_test.png"))
        let optimized = BiliEmoteImageStore.optimizedEmoteURL(for: rawEmoteURL)
        XCTAssertTrue(optimized.absoluteString.hasSuffix(".avif"), "Expected compact AVIF emote URL, got \(optimized)")

        let gifEmoteURL = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/emote/phase4_anim_test.gif"))
        let optimizedGIF = BiliEmoteImageStore.optimizedEmoteURL(for: gifEmoteURL)
        XCTAssertFalse(optimizedGIF.absoluteString.hasSuffix(".avif"), "GIF emotes must not convert to AVIF")

        // Seed only RemoteImageDecodedMemoryStore.shared (simulating RemoteImageCache.prefetch).
        let emoteImage = makeSolidImage(size: CGSize(width: 24, height: 24), color: .systemOrange)
        let cacheKey = RemoteImageDecodedMemoryStore.cacheKeyString(
            for: optimized, scale: 2, targetPixelSize: 132, decodePolicy: .standard)
        RemoteImageDecodedMemoryStore.shared.store(
            emoteImage, forCacheKey: cacheKey,
            identity: optimized.absoluteString.biliImageCacheIdentityURLString(),
            sourcePixelSize: CGSize(width: 132, height: 132))
        defer {
            BiliEmoteImageStore.shared.clear()
            _ = RemoteImageDecodedMemoryStore.shared.clear()
        }

        // Frame-0 synchronous lookup hits immediately without async fetch.
        let hit = BiliEmoteImageStore.shared.cachedImage(for: rawEmoteURL)
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit?.size, emoteImage.size)
    }

    func testDanmakuSegmentCoalescesConcurrentFetchesAndRunsOffMainThread() async throws {
        let cache = DanmakuResourceCache(ttl: 60, danmakuLimit: 8, byteCapacity: 1024 * 1024)
        let loaderCalls = OSAllocatedUnfairLock(initialState: 0)
        let expectedItem = DanmakuItem(
            id: "phase4-dm-1", time: 1.5, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "前排")

        let loader: @Sendable () async throws -> DanmakuSegmentFetchResult = {
            loaderCalls.withLock { $0 += 1 }
            try await Task.sleep(nanoseconds: 40_000_000)
            let result = DanmakuSegmentFetchResult(items: [expectedItem], isClosedByOwner: false)
            await cache.storeDanmaku(result.items, for: 888_001, segmentIndex: 1)
            return result
        }

        async let first = cache.coalescedFetchSegment(cid: 888_001, segmentIndex: 1, loader: loader)
        async let second = cache.coalescedFetchSegment(cid: 888_001, segmentIndex: 1, loader: loader)
        let (r1, r2) = try await (first, second)

        XCTAssertEqual(r1.items.map(\.id), ["phase4-dm-1"])
        XCTAssertEqual(r2.items.map(\.id), ["phase4-dm-1"])
        XCTAssertEqual(loaderCalls.withLock { $0 }, 1)
        let coalesced = await cache.inFlightCoalescedCount()
        XCTAssertEqual(coalesced, 1)
        let isCached = await cache.hasCachedDanmaku(for: 888_001, segmentIndex: 1)
        XCTAssertTrue(isCached)

        // Verify ResourceRequestLimiter.runDanmaku no longer forces execution onto @MainActor.
        let ranOnMainThread = try await ResourceRequestLimiter.shared.runDanmaku {
            Self.isRunningOnMainThread()
        }
        XCTAssertFalse(ranOnMainThread)
    }

    private nonisolated static func isRunningOnMainThread() -> Bool { Thread.isMainThread }

    private func makeSolidImage(size: CGSize, color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }
}
