import XCTest

@testable import bili

final class BiliAPIClientPlaybackStartupRaceTests: XCTestCase {
    func testAuthoritativeFallbackRequiresPlayableMedia() {
        let data = PlayURLData(
            code: 0, message: nil, durl: [], dash: nil, quality: 80, acceptQuality: [80, 32], acceptDescription: nil,
            supportFormats: [], lastPlayTime: nil, lastPlayCID: nil)
        XCTAssertFalse(
            BiliAPIClient.canUseUnavailablePreferredStartupFallback(
                data, requestedQuality: 116, isAuthoritativeSource: true))
    }

    func testParallelRoutesExcludeDeferredHedgesAndSuppressedWBI() {
        let web = StartupPlayURLRoutingPlan(
            schedulingDecision: .race, shouldRaceWBI: false, piliPlusStyleEnabled: true)
        XCTAssertEqual(web.parallelRoutes, [.webpage])
        let race = StartupPlayURLRoutingPlan(
            schedulingDecision: .race, shouldRaceWBI: true, piliPlusStyleEnabled: false)
        XCTAssertEqual(race.parallelRoutes, [.webpage, .wbi])
        let deferred = StartupPlayURLRoutingPlan(
            schedulingDecision: .init(primaryRoute: .wbi, fallbackRoute: .webpage),
            shouldRaceWBI: true, piliPlusStyleEnabled: true)
        XCTAssertTrue(deferred.parallelRoutes.isEmpty)
        XCTAssertEqual(deferred.deferredFallbackRoute(forUnacceptableResultFrom: .wbi), .webpage)
        XCTAssertNil(deferred.deferredFallbackRoute(forUnacceptableResultFrom: .webpage))
    }

    @MainActor func testPreCancelledStartupRaceThrowsInsteadOfStartingFallback() async {
        let api = AppDependencies().api
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await api.fetchRacedStartupPlayURL(
                bvid: "BVCancel", cid: 1, page: nil, requestedQuality: 80,
                requestLease: nil, requestSource: .preload)
        }
        do {
            _ = try await task.value
            XCTFail("Cancellation must propagate to the caller")
        } catch is CancellationError {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testHigherPlayableFallbackWinsRegardlessOfArrivalOrder() {
        func candidate(_ quality: Int, verified: Bool = false) -> StartupPlayURLRaceResult {
            let data = PlayURLData(
                code: 0, message: nil, durl: [PlayDURL(url: "https://example.test/video.mp4", backupURL: nil)],
                dash: nil, quality: quality, acceptQuality: [quality], acceptDescription: nil, supportFormats: [],
                lastPlayTime: nil, lastPlayCID: nil)
            return StartupPlayURLRaceResult(data: data, isVerifiedUnavailablePreferredFallback: verified)
        }
        let low = candidate(32), high = candidate(80), verified = candidate(80, verified: true)
        for (lhs, rhs) in [(low, high), (high, low)] {
            let winner = BiliAPIClient.preferredStartupRaceCandidate(lhs, rhs, requestedQuality: 116)
            XCTAssertEqual(winner?.data.quality, 80)
        }
        let tie = BiliAPIClient.preferredStartupRaceCandidate(high, verified, requestedQuality: 116)
        XCTAssertEqual(tie?.isVerifiedUnavailablePreferredFallback, true)
    }
}
