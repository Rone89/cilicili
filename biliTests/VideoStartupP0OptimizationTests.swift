import Foundation
import XCTest

@testable import bili

final class VideoStartupP0OptimizationTests: XCTestCase {
    func testHLSStartupFirstSegmentPrefetchPolicyBoundsAndTargets() {
        let wifiEnv = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false,
            isThermallyConstrained: false, thermalPressure: .nominal)
        let cellularEnv = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: false,
            isThermallyConstrained: false, thermalPressure: .nominal)

        XCTAssertTrue(
            HLSStartupFirstSegmentPrefetchPolicy.shouldPrefetchFirstSegment(
                range: HTTPByteRange(start: 1024, endInclusive: 1024 + 512 * 1024 - 1),
                isVideo: true, environment: wifiEnv))
        XCTAssertFalse(
            HLSStartupFirstSegmentPrefetchPolicy.shouldPrefetchFirstSegment(
                range: HTTPByteRange(start: 1024, endInclusive: 1024 + 2 * 1024 * 1024),
                isVideo: true, environment: wifiEnv))
        XCTAssertFalse(
            HLSStartupFirstSegmentPrefetchPolicy.shouldPrefetchFirstSegment(
                range: HTTPByteRange(start: 1024, endInclusive: 1024 + 800 * 1024),
                isVideo: true, environment: cellularEnv))
        XCTAssertTrue(
            HLSStartupFirstSegmentPrefetchPolicy.shouldPrefetchFirstSegment(
                range: HTTPByteRange(start: 512, endInclusive: 512 + 200 * 1024),
                isVideo: false, environment: wifiEnv))
        XCTAssertFalse(
            HLSStartupFirstSegmentPrefetchPolicy.shouldPrefetchFirstSegment(
                range: HTTPByteRange(start: 100, endInclusive: 99),
                isVideo: false, environment: wifiEnv))
    }

    func testCloudHistoryStartupGatePolicyReturnsZeroForFreshSinglePartVideo() {
        let wifiEnv = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false,
            isThermallyConstrained: false, thermalPressure: .nominal)
        let cellularEnv = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: false,
            isThermallyConstrained: false, thermalPressure: .nominal)

        XCTAssertEqual(
            CloudHistoryStartupGatePolicy.startupWaitBudgetNanoseconds(
                hasHistoryHint: false, isMultiPartVideo: false, environment: wifiEnv), 0)
        XCTAssertEqual(
            CloudHistoryStartupGatePolicy.startupWaitBudgetNanoseconds(
                hasHistoryHint: true, isMultiPartVideo: false, environment: wifiEnv), 60_000_000)
        XCTAssertEqual(
            CloudHistoryStartupGatePolicy.startupWaitBudgetNanoseconds(
                hasHistoryHint: false, isMultiPartVideo: true, environment: cellularEnv), 40_000_000)
    }

    @MainActor func testCachedCloudHistoryProgressReturnsImmediately() async throws {
        let aid = Int.random(in: 10_000_000...89_999_999)
        let json = #"{"progress":245.5,"last_play_cid":778899}"#
        let progress = try JSONDecoder().decode(VideoHistoryProgress.self, from: Data(json.utf8))
        await VideoPreloadCenter.shared.prefetchCloudHistoryProgress(aid: aid) { progress }
        _ = await VideoPreloadCenter.shared.cloudHistoryProgress(for: aid) { nil }

        let cached = await VideoPreloadCenter.shared.cachedCloudHistoryProgress(for: aid)
        XCTAssertEqual(cached?.progress, 245.5)
        XCTAssertEqual(cached?.lastPlayCid, 778899)
    }

    func testPreloadGateKeySupportsUGCAndPGC() throws {
        let ugcJSON = #"{"bvid":"BV1xx411c7mD","title":"UGC"}"#
        let ugc = try JSONDecoder.bili.decode(VideoItem.self, from: Data(ugcJSON.utf8))
        XCTAssertEqual(RootTabView.preloadGateKey(for: ugc), "BV1xx411c7mD")

        let pgcJSON = #"{"bvid":"","title":"PGC Ep 1","cid":12345,"pgcEpisodeID":67890,"pgcSeasonID":54321}"#
        let pgc = try JSONDecoder.bili.decode(VideoItem.self, from: Data(pgcJSON.utf8))
        let pgcKey = RootTabView.preloadGateKey(for: pgc)
        XCTAssertNotNil(pgcKey)
        XCTAssertTrue(pgcKey?.hasPrefix("pgc:") == true)

        let legacyAVJSON = #"{"bvid":"av170001","title":"Old AV"}"#
        let legacyAV = try JSONDecoder.bili.decode(VideoItem.self, from: Data(legacyAVJSON.utf8))
        XCTAssertNil(RootTabView.preloadGateKey(for: legacyAV))
    }
}
