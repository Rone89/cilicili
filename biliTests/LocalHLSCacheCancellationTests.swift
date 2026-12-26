import Foundation
import XCTest
import os

@testable import bili

final class LocalHLSCacheCancellationTests: XCTestCase {
    func testCancelledJoinerDoesNotEvictActivePendingBuildInRenditionAndRoutePlanCaches() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RenditionCancel-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let renditionCache = HLSRenditionCache(rootURL: dir)
        let routePlanCache = HLSBridgeRoutePlanCache()
        let key = "https://fixture.invalid/shared-pending.m4s"
        let sampleRendition = makeRendition(tag: "first")
        let samplePlan = HLSBridgeRoutePlan(
            videoRenditions: [sampleRendition], audioRendition: sampleRendition, masterPlaylistVersion: 7)

        // 1. HLSRenditionCache: cancelling a joiner must keep the owner's pending entry intact.
        let rGate = AsyncSignalGate()
        let rStarted = AsyncSignalGate()
        let rBuilds = OSAllocatedUnfairLock(initialState: 0)
        let rOwner = Task {
            try await renditionCache.cachedOrBuild(for: key) {
                rBuilds.withLock { $0 += 1 }
                rStarted.open()
                await rGate.wait()
                return sampleRendition
            }
        }
        await rStarted.wait()
        let rJoiner = Task {
            try await renditionCache.cachedOrBuild(for: key) {
                rBuilds.withLock { $0 += 1 }
                return sampleRendition
            }
        }
        try await Task.sleep(for: .milliseconds(25))
        rJoiner.cancel()
        do {
            _ = try await rJoiner.value
            XCTFail("Cancelled rendition joiner should throw CancellationError")
        } catch is CancellationError {}

        let rSecondJoiner = Task {
            try await renditionCache.cachedOrBuild(for: key) {
                rBuilds.withLock { $0 += 1 }
                return sampleRendition
            }
        }
        try await Task.sleep(for: .milliseconds(25))
        rGate.open()
        let ownerRes = try await rOwner.value
        let secondRes = try await rSecondJoiner.value
        XCTAssertEqual(ownerRes.state, .miss)
        XCTAssertEqual(secondRes.state, .pending)
        XCTAssertEqual(rBuilds.withLock { $0 }, 1)

        // 2. HLSBridgeRoutePlanCache: cancelling a joiner must keep the owner's pending entry intact.
        let pGate = AsyncSignalGate()
        let pStarted = AsyncSignalGate()
        let pBuilds = OSAllocatedUnfairLock(initialState: 0)
        let pOwner = Task {
            try await routePlanCache.cachedOrBuild(for: key) {
                pBuilds.withLock { $0 += 1 }
                pStarted.open()
                await pGate.wait()
                return samplePlan
            }
        }
        await pStarted.wait()
        let pJoiner = Task {
            try await routePlanCache.cachedOrBuild(for: key) {
                pBuilds.withLock { $0 += 1 }
                return samplePlan
            }
        }
        try await Task.sleep(for: .milliseconds(25))
        pJoiner.cancel()
        do {
            _ = try await pJoiner.value
            XCTFail("Cancelled route plan joiner should throw CancellationError")
        } catch is CancellationError {}

        let pSecondJoiner = Task {
            try await routePlanCache.cachedOrBuild(for: key) {
                pBuilds.withLock { $0 += 1 }
                return samplePlan
            }
        }
        try await Task.sleep(for: .milliseconds(25))
        pGate.open()
        let pOwnerRes = try await pOwner.value
        let pSecondRes = try await pSecondJoiner.value
        XCTAssertEqual(pOwnerRes.state, .miss)
        XCTAssertEqual(pSecondRes.state, .pending)
        XCTAssertEqual(pBuilds.withLock { $0 }, 1)
    }

    func testStaleBuildAfterRemoveAllDoesNotRepopulateCacheOrWipeReplacement() async throws {
        let routePlanCache = HLSBridgeRoutePlanCache()
        let key = "https://fixture.invalid/invalidation-race.m4s"
        let staleRendition = makeRendition(tag: "stale")
        let freshRendition = makeRendition(tag: "fresh")
        let stalePlan = HLSBridgeRoutePlan(
            videoRenditions: [staleRendition], audioRendition: staleRendition, masterPlaylistVersion: 6)
        let freshPlan = HLSBridgeRoutePlan(
            videoRenditions: [freshRendition], audioRendition: freshRendition, masterPlaylistVersion: 7)

        let staleGate = AsyncSignalGate()
        let staleStarted = AsyncSignalGate()
        let freshGate = AsyncSignalGate()
        let freshStarted = AsyncSignalGate()
        let freshBuilds = OSAllocatedUnfairLock(initialState: 0)

        let staleOwner = Task {
            try await routePlanCache.cachedOrBuild(for: key) {
                staleStarted.open()
                await staleGate.wait()
                return stalePlan
            }
        }
        await staleStarted.wait()
        await routePlanCache.removeAll()

        let freshOwner = Task {
            try await routePlanCache.cachedOrBuild(for: key) {
                freshBuilds.withLock { $0 += 1 }
                freshStarted.open()
                await freshGate.wait()
                return freshPlan
            }
        }
        await freshStarted.wait()

        // Release stale owner while fresh build is still in flight.
        staleGate.open()
        _ = try await staleOwner.value
        XCTAssertNil(routePlanCache.peek(for: key), "Stale build must not repopulate syncMirror after removeAll")

        // A new caller must still join the intact fresh build rather than starting a duplicate.
        let joiner = Task {
            try await routePlanCache.cachedOrBuild(for: key) {
                freshBuilds.withLock { $0 += 1 }
                return freshPlan
            }
        }
        try await Task.sleep(for: .milliseconds(25))
        freshGate.open()
        let freshRes = try await freshOwner.value
        let joinerRes = try await joiner.value
        XCTAssertEqual(freshRes.state, .miss)
        XCTAssertEqual(joinerRes.state, .pending)
        let joinerVersion = await MainActor.run { joinerRes.plan.masterPlaylistVersion }
        let peekedVersion = await MainActor.run { routePlanCache.peek(for: key)?.masterPlaylistVersion }
        XCTAssertEqual(joinerVersion, 7)
        XCTAssertEqual(freshBuilds.withLock { $0 }, 1)
        XCTAssertEqual(peekedVersion, 7)
    }

    private func makeRendition(tag: String) -> HLSRendition {
        HLSRendition(
            sourceURL: URL(string: "https://fixture.invalid/\(tag).m4s")!,
            fallbackSourceURLs: [],
            mediaType: .video,
            quality: 80,
            initialization: HTTPByteRange(start: 0, endInclusive: 511),
            initializationData: nil,
            references: [],
            targetDuration: 4,
            bandwidth: 2_000_000,
            codec: "avc1.640028",
            mediaTimeOffset: 0,
            baseMediaDecodeTimeOffsetTicks: 0,
            dynamicRange: .sdr,
            dolbyVisionConfiguration: nil,
            hlsBaseLayerCodec: nil,
            dimensions: CGSize(width: 1920, height: 1080),
            frameRate: 30)
    }
}

private final class AsyncSignalGate: Sendable {
    private struct State: Sendable {
        var isOpen = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func wait() async {
        await withCheckedContinuation { continuation in
            let immediate = state.withLock { s -> Bool in
                if s.isOpen { return true }
                s.waiters.append(continuation)
                return false
            }
            if immediate { continuation.resume() }
        }
    }

    func open() {
        let waiters = state.withLock { s -> [CheckedContinuation<Void, Never>] in
            guard !s.isOpen else { return [] }
            s.isOpen = true
            let pending = s.waiters
            s.waiters.removeAll(keepingCapacity: false)
            return pending
        }
        waiters.forEach { $0.resume() }
    }
}
