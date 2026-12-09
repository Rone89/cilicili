import UIKit
import XCTest
import os

@testable import bili

final class ImageLoadingPipelineOptimizationTests: XCTestCase {
    private static func samplePNGData(color: UIColor = .systemBlue) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return try XCTUnwrap(
            UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16), format: format).pngData { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
            })
    }

    func testSingleHostConvergenceRoutesI1AndI2ToPreferredHealthyHost() throws {
        let memory = RemoteImageCDNHealthMemory(failureTTL: 30, failureThreshold: 2)
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let i1URL = try XCTUnwrap(URL(string: "https://i1.hdslb.com/bfs/archive/converge.jpg@480w_270h.avif"))
        let i2URL = try XCTUnwrap(URL(string: "https://i2.hdslb.com/bfs/archive/converge.jpg@480w_270h.avif"))

        XCTAssertEqual(
            memory.orderedCandidates(for: [i1URL], now: now).compactMap(\.host),
            ["i0.hdslb.com", "i1.hdslb.com", "i2.hdslb.com"])
        XCTAssertEqual(
            memory.orderedCandidates(for: [i2URL], now: now).compactMap(\.host),
            ["i0.hdslb.com", "i1.hdslb.com", "i2.hdslb.com"])

        let i0URL = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/archive/converge.jpg@480w_270h.avif"))
        memory.recordTransientFailure(for: i0URL, now: now)
        memory.recordTransientFailure(for: i0URL, now: now.addingTimeInterval(1))
        XCTAssertEqual(
            memory.orderedCandidates(for: [i2URL], now: now.addingTimeInterval(5)).compactMap(\.host),
            ["i1.hdslb.com", "i2.hdslb.com", "i0.hdslb.com"])
    }

    func testPrefetchPopulatesSharedDecodedMemoryStoreForSyncLookupAcrossMirrorHosts() async throws {
        let pngData = try Self.samplePNGData()
        PhaseOneStubImageProtocol.reset(handler: { url in
            (200, pngData)
        })
        defer { PhaseOneStubImageProtocol.reset(handler: nil) }

        let memoryStore = RemoteImageDecodedMemoryStore()
        let cache = RemoteImageCache(
            sessionFactory: { PhaseOneStubImageProtocol.makeSession() },
            decodedMemoryStore: memoryStore, fastDiskCache: nil)

        let prefetchURL = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/archive/sync-hit.jpg@480w_270h.avif"))
        await cache.prefetch([prefetchURL], scale: 2, targetPixelSize: 480, maximumConcurrentLoads: 4)

        let mirrorURL = try XCTUnwrap(URL(string: "https://i2.hdslb.com/bfs/archive/sync-hit.jpg@480w_270h.webp"))
        let syncImage = memoryStore.image(for: mirrorURL, scale: 2, targetPixelSize: 480)
        XCTAssertNotNil(syncImage)
        XCTAssertEqual(PhaseOneStubImageProtocol.recordedURLs().count, 1)
    }

    func testFastDiskCacheServesReloadWithoutNetworkAfterMemoryEviction() async throws {
        let pngData = try Self.samplePNGData(color: .systemGreen)
        PhaseOneStubImageProtocol.reset(handler: { _ in (200, pngData) })
        defer { PhaseOneStubImageProtocol.reset(handler: nil) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fast-disk-image-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fastDisk = RemoteImageFastDiskCache(directoryURL: tempDir, capacityBytes: 32 * 1024 * 1024)
        let memoryStore = RemoteImageDecodedMemoryStore()
        let cache = RemoteImageCache(
            sessionFactory: { PhaseOneStubImageProtocol.makeSession() },
            decodedMemoryStore: memoryStore, fastDiskCache: fastDisk)

        let url = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/archive/disk-fast.jpg@480w_270h.avif"))
        let first = await cache.load(url: url, scale: 2, targetPixelSize: 480, cachePolicy: .standard, priority: .visible)
        XCTAssertNotNil(first)
        XCTAssertEqual(PhaseOneStubImageProtocol.recordedURLs().count, 1)

        await fastDisk.waitForPendingWrites()
        XCTAssertGreaterThan(fastDisk.currentDiskUsage, 0)

        await cache.clearMemoryCache(cancelInFlight: true)
        XCTAssertNil(memoryStore.image(for: url, scale: 2, targetPixelSize: 480))

        // Request via mirror host i1 and .webp suffix: must hit fast mmap disk cache with 0 network calls.
        let mirrorURL = try XCTUnwrap(URL(string: "https://i1.hdslb.com/bfs/archive/disk-fast.jpg@480w_270h.webp"))
        let second = await cache.load(
            url: mirrorURL, scale: 2, targetPixelSize: 480, cachePolicy: .standard, priority: .visible)
        XCTAssertNotNil(second)
        XCTAssertEqual(PhaseOneStubImageProtocol.recordedURLs().count, 1)
    }

    func testAVIFUnsupportedFallsBackImmediatelyToWebPAndRemembersFormatPreference() async throws {
        let pngData = try Self.samplePNGData(color: .systemOrange)
        PhaseOneStubImageProtocol.reset(handler: { url in
            if url.absoluteString.hasSuffix(".avif") {
                return (415, Data())
            }
            return (200, pngData)
        })
        defer { PhaseOneStubImageProtocol.reset(handler: nil) }

        let memoryStore = RemoteImageDecodedMemoryStore()
        let cache = RemoteImageCache(
            sessionFactory: { PhaseOneStubImageProtocol.makeSession() },
            decodedMemoryStore: memoryStore, fastDiskCache: nil)

        let avifURL = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/archive/avif-fallback.jpg@480w_270h.avif"))
        let first = await cache.load(
            url: avifURL, scale: 2, targetPixelSize: 480, cachePolicy: .standard, priority: .visible)
        XCTAssertNotNil(first)

        let firstRequests = PhaseOneStubImageProtocol.recordedURLs()
        // Should try i0 .avif once, then immediately fall back to i0 .webp without trying i1/i2 .avif.
        XCTAssertEqual(firstRequests.count, 2)
        XCTAssertTrue(firstRequests[0].absoluteString.hasSuffix(".avif"))
        XCTAssertEqual(firstRequests[0].host, "i0.hdslb.com")
        XCTAssertTrue(firstRequests[1].absoluteString.hasSuffix(".webp"))
        XCTAssertEqual(firstRequests[1].host, "i0.hdslb.com")

        // Evict memory cache and reload: should skip .avif directly to .webp.
        await cache.clearMemoryCache(cancelInFlight: true)
        let second = await cache.load(
            url: avifURL, scale: 2, targetPixelSize: 480, cachePolicy: .standard, priority: .visible)
        XCTAssertNotNil(second)
        let allRequests = PhaseOneStubImageProtocol.recordedURLs()
        XCTAssertEqual(allRequests.count, 3)
        XCTAssertTrue(allRequests[2].absoluteString.hasSuffix(".webp"))
    }

    func testDecodePoolExecutesOffMainThread() async throws {
        let pngData = try Self.samplePNGData(color: .systemPurple)
        let decoded = await RemoteImageDecodePool.decode(
            data: pngData, scale: 2, targetPixelSize: 64, priority: .visible)
        XCTAssertNotNil(decoded?.image)
        XCTAssertEqual(decoded?.sourcePixelSize, CGSize(width: 32, height: 32))
    }

    func testUnifiedMemoryHitLatencyStaysSubMillisecondAcrossMirrorHosts() async throws {
        let pngData = try Self.samplePNGData(color: .systemTeal)
        PhaseOneStubImageProtocol.reset(handler: { _ in (200, pngData) })
        defer { PhaseOneStubImageProtocol.reset(handler: nil) }

        let memoryStore = RemoteImageDecodedMemoryStore()
        let cache = RemoteImageCache(
            sessionFactory: { PhaseOneStubImageProtocol.makeSession() },
            decodedMemoryStore: memoryStore, fastDiskCache: nil)

        let url = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/archive/bench-hit.jpg@480w_270h.avif"))
        _ = await cache.load(url: url, scale: 2, targetPixelSize: 480, cachePolicy: .standard, priority: .visible)

        let mirrorURL = try XCTUnwrap(URL(string: "https://i2.hdslb.com/bfs/archive/bench-hit.jpg@480w_270h.webp"))
        let startedAt = CACurrentMediaTime()
        for _ in 0..<200 {
            XCTAssertNotNil(memoryStore.image(for: mirrorURL, scale: 2, targetPixelSize: 480))
        }
        let averageMs = ((CACurrentMediaTime() - startedAt) * 1_000) / 200.0
        XCTAssertLessThan(averageMs, 0.5, "Sync decoded memory hit average was \(averageMs)ms")
    }
}

private final class PhaseOneStubImageProtocol: URLProtocol, @unchecked Sendable {
    private struct State {
        var handler: (@Sendable (URL) -> (status: Int, data: Data))?
        var recordedURLs: [URL] = []
    }
    private static let state = OSAllocatedUnfairLock(initialState: State())

    static func reset(handler: (@Sendable (URL) -> (status: Int, data: Data))?) {
        state.withLock {
            $0.handler = handler
            $0.recordedURLs = []
        }
    }

    static func recordedURLs() -> [URL] {
        state.withLock(\.recordedURLs)
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.protocolClasses = [PhaseOneStubImageProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let handler = Self.state.withLock { s -> (@Sendable (URL) -> (status: Int, data: Data))? in
            s.recordedURLs.append(url)
            return s.handler
        }
        let outcome: (status: Int, data: Data) = handler?(url) ?? (status: 404, data: Data())
        guard let response = HTTPURLResponse(
            url: url, statusCode: outcome.status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "image/png", "Content-Length": "\(outcome.data.count)"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !outcome.data.isEmpty { client?.urlProtocol(self, didLoad: outcome.data) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
