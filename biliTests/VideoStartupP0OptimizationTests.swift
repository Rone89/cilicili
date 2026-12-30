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

    func testLocalHLSSessionPathRouterSplitsAndRejectsInvalidPaths() {
        let baseURL = LocalHLSSessionPathRouter.baseURL(port: 54321, sessionID: "sess1234")
        XCTAssertEqual(baseURL?.absoluteString, "http://127.0.0.1:54321/s/sess1234")

        let parsed = LocalHLSSessionPathRouter.split(path: "/s/sess1234/media/video/segment-0.m4s")
        XCTAssertEqual(parsed?.sessionID, "sess1234")
        XCTAssertEqual(parsed?.relativePath, "/media/video/segment-0.m4s")

        XCTAssertNil(LocalHLSSessionPathRouter.split(path: "/master.m3u8"))
        XCTAssertNil(LocalHLSSessionPathRouter.split(path: "/s/"))
        XCTAssertNil(LocalHLSSessionPathRouter.split(path: "/s/onlysession"))
    }

    func testHLSStartupFirstSegmentPrefetchStrategyUsesFastFallbackForMultiCDNOnWifi() {
        let wifiEnv = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false,
            isThermallyConstrained: false, thermalPressure: .nominal)
        let cellularEnv = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: false,
            isThermallyConstrained: false, thermalPressure: .nominal)

        XCTAssertEqual(
            HLSStartupFirstSegmentPrefetchPolicy.fetchStrategy(sourceURLCount: 2, environment: wifiEnv),
            .fastFallback)
        XCTAssertEqual(
            HLSStartupFirstSegmentPrefetchPolicy.fetchStrategy(sourceURLCount: 1, environment: wifiEnv),
            .sequential)
        XCTAssertEqual(
            HLSStartupFirstSegmentPrefetchPolicy.fetchStrategy(sourceURLCount: 2, environment: cellularEnv),
            .sequential)
    }

    func testHLSSourcePreferenceCacheTopPreferredHostOriginsRanksFastestHostFirst() async {
        let tempDir = URL.temporaryDirectory.appending(path: "HostPrefTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let cache = HLSSourcePreferenceCache(directory: tempDir)

        let slowURL = URL(string: "https://slow-cdn.bilivideo.com/v1/a.m4s")!
        let fastURL = URL(string: "https://fast-cdn.bilivideo.com/v1/a.m4s")!
        await cache.recordResult(
            url: slowURL, for: [slowURL, fastURL], elapsedMilliseconds: 420,
            bytes: 128 * 1024, succeeded: true, networkClass: .wifi)
        await cache.recordResult(
            url: fastURL, for: [slowURL, fastURL], elapsedMilliseconds: 35,
            bytes: 512 * 1024, succeeded: true, networkClass: .wifi)

        let origins = await cache.topPreferredHostOrigins(limit: 2, networkClass: .wifi)
        XCTAssertEqual(
            origins.map(\.absoluteString),
            ["https://fast-cdn.bilivideo.com/", "https://slow-cdn.bilivideo.com/"])
    }

    func testVideoPlaybackStandbyPolicyMatrix() {
        XCTAssertTrue(
            VideoPlaybackStandbyPolicy.shouldAllowPrewarm(
                trigger: .userPress, autoplayEnabled: true, isAudioOnly: false, isConstrainedNetwork: false,
                isConservativePlayback: false, isLowPowerMode: false, thermalState: .nominal, isRunningXCTests: false))
        XCTAssertTrue(
            VideoPlaybackStandbyPolicy.shouldAllowPrewarm(
                trigger: .userPress, autoplayEnabled: true, isAudioOnly: false, isConstrainedNetwork: false,
                isConservativePlayback: true, isLowPowerMode: false, thermalState: .fair, isRunningXCTests: false))
        XCTAssertFalse(
            VideoPlaybackStandbyPolicy.shouldAllowPrewarm(
                trigger: .postFirstFrameNext, autoplayEnabled: true, isAudioOnly: false, isConstrainedNetwork: false,
                isConservativePlayback: true, isLowPowerMode: false, thermalState: .nominal, isRunningXCTests: false))
        XCTAssertFalse(
            VideoPlaybackStandbyPolicy.shouldAllowPrewarm(
                trigger: .userPress, autoplayEnabled: false, isAudioOnly: false, isConstrainedNetwork: false,
                isConservativePlayback: false, isLowPowerMode: false, thermalState: .nominal, isRunningXCTests: false))
        XCTAssertFalse(
            VideoPlaybackStandbyPolicy.shouldAllowPrewarm(
                trigger: .userPress, autoplayEnabled: true, isAudioOnly: true, isConstrainedNetwork: false,
                isConservativePlayback: false, isLowPowerMode: false, thermalState: .nominal, isRunningXCTests: false))
        XCTAssertFalse(
            VideoPlaybackStandbyPolicy.shouldAllowPrewarm(
                trigger: .userPress, autoplayEnabled: true, isAudioOnly: false, isConstrainedNetwork: true,
                isConservativePlayback: false, isLowPowerMode: false, thermalState: .nominal, isRunningXCTests: false))
        XCTAssertFalse(
            VideoPlaybackStandbyPolicy.shouldAllowPrewarm(
                trigger: .userPress, autoplayEnabled: true, isAudioOnly: false, isConstrainedNetwork: false,
                isConservativePlayback: false, isLowPowerMode: true, thermalState: .nominal, isRunningXCTests: false))
        XCTAssertFalse(
            VideoPlaybackStandbyPolicy.shouldAllowPrewarm(
                trigger: .userPress, autoplayEnabled: true, isAudioOnly: false, isConstrainedNetwork: false,
                isConservativePlayback: false, isLowPowerMode: false, thermalState: .serious, isRunningXCTests: false))
    }

    @MainActor func testVideoPlaybackStandbyPoolSingleSlotEvictionExpiryAndConsumeOnce() {
        let pool = VideoPlaybackStandbyPool(entryTTL: 10)
        let variant80 = PlayVariant(
            quality: 80, title: "1080P",
            videoURL: URL(string: "https://cdn.example.com/v80.m4s"),
            audioURL: URL(string: "https://cdn.example.com/a.m4s"),
            videoStream: nil, audioStream: nil,
            codec: "avc1", resolution: "1920x1080", frameRate: "60",
            bandwidth: 4_000_000, isHDR: false, badge: nil)
        let variant64 = PlayVariant(
            quality: 64, title: "720P",
            videoURL: URL(string: "https://cdn.example.com/v64.m4s"),
            audioURL: URL(string: "https://cdn.example.com/a.m4s"),
            videoStream: nil, audioStream: nil,
            codec: "avc1", resolution: "1280x720", frameRate: "30",
            bandwidth: 2_000_000, isHDR: false, badge: nil)

        let player1 = PlayerStateViewModel(
            videoURL: variant80.videoURL, audioURL: variant80.audioURL, title: "V1",
            referer: "https://www.bilibili.com/video/BV1", metricsID: "BV1")
        let player2 = PlayerStateViewModel(
            videoURL: variant80.videoURL, audioURL: variant80.audioURL, title: "V2",
            referer: "https://www.bilibili.com/video/BV2", metricsID: "BV2")

        pool.storeForTesting(
            bvid: "BV1", cid: 101, variant: variant80, cdnPreference: .automatic,
            playerViewModel: player1, createdAt: 100)
        XCTAssertEqual(pool.currentEntryBVID, "BV1")

        pool.storeForTesting(
            bvid: "BV2", cid: 202, variant: variant80, cdnPreference: .automatic,
            playerViewModel: player2, createdAt: 105)
        XCTAssertEqual(pool.currentEntryBVID, "BV2")
        XCTAssertTrue(player1.isTerminated)

        XCTAssertNil(
            pool.consume(bvid: "BV2", cid: 202, variant: variant80, cdnPreference: .automatic, now: 120))
        XCTAssertFalse(pool.hasActiveEntry)
        XCTAssertTrue(player2.isTerminated)

        let player3 = PlayerStateViewModel(
            videoURL: variant80.videoURL, audioURL: variant80.audioURL, title: "V3",
            referer: "https://www.bilibili.com/video/BV3", metricsID: "BV3")
        pool.storeForTesting(
            bvid: "BV3", cid: 303, variant: variant80, cdnPreference: .automatic,
            playerViewModel: player3, createdAt: 200)
        XCTAssertNil(
            pool.consume(bvid: "BV3", cid: 303, variant: variant64, cdnPreference: .automatic, now: 202))
        XCTAssertFalse(pool.hasActiveEntry)
        XCTAssertTrue(player3.isTerminated)

        let player4 = PlayerStateViewModel(
            videoURL: variant80.videoURL, audioURL: variant80.audioURL, title: "V4",
            referer: "https://www.bilibili.com/video/BV4", metricsID: "BV4")
        pool.storeForTesting(
            bvid: "BV4", cid: 404, variant: variant80, cdnPreference: .automatic,
            playerViewModel: player4, createdAt: 300)
        let consumed = pool.consume(
            bvid: "BV4", cid: 404, variant: variant80, cdnPreference: .automatic, now: 302)
        XCTAssertTrue(consumed === player4)
        XCTAssertFalse(pool.hasActiveEntry)
        XCTAssertNil(
            pool.consume(bvid: "BV4", cid: 404, variant: variant80, cdnPreference: .automatic, now: 303))
        player4.stop(reason: .navigation)
    }

    func testVideoNextPlaybackPreloadPolicyFilteringAndPrioritization() throws {
        XCTAssertTrue(
            VideoDetailViewModel.VideoNextPlaybackPreloadPolicy.shouldPreloadAfterFirstFrame(
                isInvalidated: false, usesStartupCaches: true,
                environment: PlaybackEnvironment(
                    networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false,
                    thermalPressure: .nominal)))
        XCTAssertFalse(
            VideoDetailViewModel.VideoNextPlaybackPreloadPolicy.shouldPreloadAfterFirstFrame(
                isInvalidated: true, usesStartupCaches: true))
        XCTAssertFalse(
            VideoDetailViewModel.VideoNextPlaybackPreloadPolicy.shouldPreloadAfterFirstFrame(
                isInvalidated: false, usesStartupCaches: true,
                environment: PlaybackEnvironment(
                    networkClass: .cellular, isLowPowerModeEnabled: false, isThermallyConstrained: false,
                    thermalPressure: .nominal)))

        let current = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"aid":1,"bvid":"BVcurrent","cid":1,"title":"Current"}"#.utf8))
        let legacy = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"aid":2,"bvid":"av123","cid":2,"title":"AV"}"#.utf8))
        let noCID = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"aid":3,"bvid":"BVnocid","title":"NoCID"}"#.utf8))
        let withCID1 = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"aid":4,"bvid":"BVwithcid1","cid":44,"title":"WithCID1"}"#.utf8))
        let dupCID1 = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"aid":4,"bvid":"BVwithcid1","cid":44,"title":"Dup"}"#.utf8))
        let withCID2 = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"aid":5,"bvid":"BVwithcid2","cid":55,"title":"WithCID2"}"#.utf8))

        let selected = VideoDetailViewModel.VideoNextPlaybackPreloadPolicy.relatedPreloadCandidates(
            from: [current, legacy, noCID, withCID1, dupCID1, withCID2], currentBVID: "BVcurrent", limit: 2)
        XCTAssertEqual(selected.map(\.bvid), ["BVwithcid1", "BVwithcid2"])
    }

    @MainActor func testHomeFeedPreloadActionsStableVisibleRoutePlanBudget() {
        let wifiEnv = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let cellEnv = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let constrainedEnv = PlaybackEnvironment(
            networkClass: .constrained, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let lowPowerCellEnv = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: true, isThermallyConstrained: false,
            thermalPressure: .nominal)
        XCTAssertTrue(
            HomeFeedPreloadActions.shouldWarmRoutePlanForStableVisibleCard(
                routePlanWarmedCount: 0, positionInViewportBatch: 0, environment: wifiEnv))
        XCTAssertTrue(
            HomeFeedPreloadActions.shouldWarmRoutePlanForStableVisibleCard(
                routePlanWarmedCount: 35, positionInViewportBatch: 5, environment: wifiEnv))
        XCTAssertFalse(
            HomeFeedPreloadActions.shouldWarmRoutePlanForStableVisibleCard(
                routePlanWarmedCount: 36, positionInViewportBatch: 0, environment: wifiEnv))
        XCTAssertFalse(
            HomeFeedPreloadActions.shouldWarmRoutePlanForStableVisibleCard(
                routePlanWarmedCount: 0, positionInViewportBatch: 6, environment: wifiEnv))
        XCTAssertTrue(
            HomeFeedPreloadActions.shouldWarmRoutePlanForStableVisibleCard(
                routePlanWarmedCount: 0, positionInViewportBatch: 0, environment: cellEnv))
        XCTAssertTrue(
            HomeFeedPreloadActions.shouldWarmRoutePlanForStableVisibleCard(
                routePlanWarmedCount: 27, positionInViewportBatch: 3, environment: cellEnv))
        XCTAssertFalse(
            HomeFeedPreloadActions.shouldWarmRoutePlanForStableVisibleCard(
                routePlanWarmedCount: 0, positionInViewportBatch: 4, environment: cellEnv))
        XCTAssertFalse(
            HomeFeedPreloadActions.shouldWarmRoutePlanForStableVisibleCard(
                routePlanWarmedCount: 28, positionInViewportBatch: 0, environment: cellEnv))
        XCTAssertFalse(
            HomeFeedPreloadActions.shouldWarmRoutePlanForStableVisibleCard(
                routePlanWarmedCount: 0, positionInViewportBatch: 0, environment: constrainedEnv))
        XCTAssertFalse(
            HomeFeedPreloadActions.shouldWarmRoutePlanForStableVisibleCard(
                routePlanWarmedCount: 0, positionInViewportBatch: 0, environment: lowPowerCellEnv))
        XCTAssertEqual(HomeFeedPreloadActions.stableVisiblePreloadLimit(for: wifiEnv), 64)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisiblePreloadLimit(for: cellEnv), 32)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisiblePreloadLimit(for: constrainedEnv), 0)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisiblePreloadLimit(for: lowPowerCellEnv), 0)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisibleRoutePlanLimit(for: wifiEnv), 36)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisibleRoutePlanLimit(for: cellEnv), 28)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisibleRoutePlanLimit(for: constrainedEnv), 0)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisibleRoutePlanLimit(for: lowPowerCellEnv), 0)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisibleRoutePlanPerBatchLimit(for: wifiEnv), 6)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisibleRoutePlanPerBatchLimit(for: cellEnv), 4)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisibleRoutePlanPerBatchLimit(for: constrainedEnv), 0)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisibleViewportBatchLimit(for: wifiEnv), 8)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisibleViewportBatchLimit(for: cellEnv), 4)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisibleViewportBatchLimit(for: constrainedEnv), 0)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisiblePreloadDelayNanoseconds(for: wifiEnv), 160_000_000)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisiblePreloadDelayNanoseconds(for: cellEnv), 200_000_000)
    }

    func testPlayableFallbackDeadlineExperimentDefaultsEnabledAndRespectsOverride() {
        XCTAssertTrue(PlayableFallbackDeadlineExperiment.defaultIsEnabled)
        let suiteName = "PlayableFallbackDeadlineTest-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        XCTAssertTrue(PlayableFallbackDeadlineExperiment.stored(in: defaults))
        defaults.set(false, forKey: PlayableFallbackDeadlineExperiment.storageKey)
        XCTAssertFalse(PlayableFallbackDeadlineExperiment.stored(in: defaults))
    }

    func testHomePaginationChecksEveryItemInTheActualPrefetchWindow() {
        struct Row: Identifiable { let id: Int }
        let rows = (1...20).map { Row(id: $0) }
        let window = HomeViewModel.paginationPrefetchWindow
        XCTAssertEqual(rows.indices.filter { window.contains(index: $0, count: rows.count) }, Array(14..<20))
        XCTAssertEqual(rows.filter { window.contains($0, in: rows) }.map(\.id), Array(15...20))
        XCTAssertFalse(window.contains(index: 20, count: rows.count))
        XCTAssertFalse(window.contains(rows[0], in: []))
        XCTAssertTrue(window.contains(rows[0], in: [rows[0]]))
        XCTAssertTrue(window.contains(rows[0], in: rows + [rows[0]]))
    }

    func testFavoriteFolderPaginationPolicyPrefetchWindow() {
        let ids = (1...20).map { "BV\($0)" }
        let triggers = FavoriteFolderPaginationPolicy.prefetchTriggerIDs(for: ids)
        XCTAssertEqual(triggers, Set(["BV15", "BV16", "BV17", "BV18", "BV19", "BV20"]))
        XCTAssertTrue(
            FavoriteFolderPaginationPolicy.shouldTriggerPrefetch(
                currentID: "BV15", prefetchTriggerIDs: triggers, usesLocalArrangement: false,
                hasMore: true, isLoading: false))
        XCTAssertFalse(
            FavoriteFolderPaginationPolicy.shouldTriggerPrefetch(
                currentID: "BV14", prefetchTriggerIDs: triggers, usesLocalArrangement: false,
                hasMore: true, isLoading: false))
        XCTAssertFalse(
            FavoriteFolderPaginationPolicy.shouldTriggerPrefetch(
                currentID: "BV20", prefetchTriggerIDs: triggers, usesLocalArrangement: true,
                hasMore: true, isLoading: false))
    }

    @MainActor func testVideoPlaybackStandbyPoolPrepareKeyAndCIDScopedClear() {
        XCTAssertEqual(
            VideoPlaybackStandbyPool.prepareKey(bvid: "BV1abc", cid: 123, pgcEpisodeID: nil, cdnPreference: .automatic),
            "BV1abc|123|automatic")
        XCTAssertEqual(
            VideoPlaybackStandbyPool.prepareKey(bvid: "", cid: nil, pgcEpisodeID: 9988, cdnPreference: .automatic),
            "pgc:9988|0|automatic")

        let pool = VideoPlaybackStandbyPool(entryTTL: 10)
        let variant = PlayVariant(
            quality: 80, title: "1080P",
            videoURL: URL(string: "https://cdn.example.com/v80.m4s"),
            audioURL: URL(string: "https://cdn.example.com/a.m4s"),
            videoStream: nil, audioStream: nil,
            codec: "avc1", resolution: "1920x1080", frameRate: "60",
            bandwidth: 4_000_000, isHDR: false, badge: nil)
        let p2Player = PlayerStateViewModel(
            videoURL: variant.videoURL, audioURL: variant.audioURL, title: "P2",
            referer: "https://www.bilibili.com/video/BVmulti", metricsID: "BVmulti")
        pool.storeForTesting(
            bvid: "BVmulti", cid: 202, variant: variant, cdnPreference: .automatic,
            playerViewModel: p2Player, createdAt: 100)

        // Clearing P1 (cid 101) must NOT evict pre-decoded P2 (cid 202) of the same bvid.
        pool.clearIfHolding(bvid: "BVmulti", cid: 101, reason: "incompatibleAdoption")
        XCTAssertTrue(pool.hasActiveEntry)
        XCTAssertFalse(p2Player.isTerminated)

        pool.clearIfHolding(bvid: "BVmulti", cid: 202, reason: "incompatibleAdoption")
        XCTAssertFalse(pool.hasActiveEntry)
        XCTAssertTrue(p2Player.isTerminated)
    }

    func testHLSBootstrapCombinedLimitsExpandOnWiFiAndStayConservativeOnCellular() {
        let wifiEnv = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let cellEnv = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let constrainedEnv = PlaybackEnvironment(
            networkClass: .constrained, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let lowPowerCellEnv = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: true, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let wifiLimits = LocalHLSBridge.bootstrapCombinedLimits(environment: wifiEnv)
        let cellLimits = LocalHLSBridge.bootstrapCombinedLimits(environment: cellEnv)
        let constrainedLimits = LocalHLSBridge.bootstrapCombinedLimits(environment: constrainedEnv)
        let lowPowerCellLimits = LocalHLSBridge.bootstrapCombinedLimits(environment: lowPowerCellEnv)
        XCTAssertEqual(wifiLimits.maxRangeBytes, 512 * 1024)
        XCTAssertEqual(wifiLimits.maxGapBytes, 64 * 1024)
        XCTAssertEqual(cellLimits.maxRangeBytes, 384 * 1024)
        XCTAssertEqual(cellLimits.maxGapBytes, 48 * 1024)
        XCTAssertEqual(constrainedLimits.maxRangeBytes, 256 * 1024)
        XCTAssertEqual(constrainedLimits.maxGapBytes, 32 * 1024)
        XCTAssertEqual(lowPowerCellLimits.maxRangeBytes, 256 * 1024)
        XCTAssertEqual(lowPowerCellLimits.maxGapBytes, 32 * 1024)

        let initRange = HTTPByteRange(start: 0, endInclusive: 1023)
        let mediumSidx = HTTPByteRange(start: 40_000, endInclusive: 340_000)
        let largeSidx = HTTPByteRange(start: 40_000, endInclusive: 380_000)
        XCTAssertNotNil(
            LocalHLSBridge.combinedBootstrapRange(
                initialization: initRange, indexRange: mediumSidx, environment: cellEnv))
        XCTAssertNil(
            LocalHLSBridge.combinedBootstrapRange(
                initialization: initRange, indexRange: largeSidx, environment: constrainedEnv))
        XCTAssertNil(
            LocalHLSBridge.combinedBootstrapRange(
                initialization: initRange, indexRange: largeSidx, environment: lowPowerCellEnv))
        XCTAssertNotNil(
            LocalHLSBridge.combinedBootstrapRange(
                initialization: initRange, indexRange: largeSidx, environment: wifiEnv))
    }

    func testCellularStartupTailRescuePoliciesAllowNormalCellularAndGateConstrained() {
        let cellEnv = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let constrainedEnv = PlaybackEnvironment(
            networkClass: .constrained, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let lowPowerCellEnv = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: true, isThermallyConstrained: false,
            thermalPressure: .nominal)

        XCTAssertTrue(
            LocalHLSBridge.shouldHedgeStartupRange(
                path: "/media/video/segment-0.m4s", sourceURLCount: 2,
                environment: cellEnv, startupMediaHedgeActive: true))
        XCTAssertFalse(
            LocalHLSBridge.shouldHedgeStartupRange(
                path: "/media/video/segment-0.m4s", sourceURLCount: 1,
                environment: cellEnv, startupMediaHedgeActive: true))
        XCTAssertFalse(
            LocalHLSBridge.shouldHedgeStartupRange(
                path: "/media/video/segment-0.m4s", sourceURLCount: 2,
                environment: constrainedEnv, startupMediaHedgeActive: true))
        XCTAssertFalse(
            LocalHLSBridge.shouldHedgeStartupRange(
                path: "/media/video/segment-0.m4s", sourceURLCount: 2,
                environment: lowPowerCellEnv, startupMediaHedgeActive: true))

        XCTAssertFalse(
            LocalHLSBridge.shouldSessionAvoidSlowStartupHost(
                path: "/media/video/init.mp4", elapsedMilliseconds: 950, bytes: 1_024,
                sourceURLCount: 2, environment: cellEnv))
        XCTAssertTrue(
            LocalHLSBridge.shouldSessionAvoidSlowStartupHost(
                path: "/media/video/init.mp4", elapsedMilliseconds: 1_150, bytes: 1_024,
                sourceURLCount: 2, environment: cellEnv))
        XCTAssertTrue(
            LocalHLSBridge.shouldSessionAvoidSlowStartupHost(
                path: "/media/video/segment-0.m4s", elapsedMilliseconds: 2_300, bytes: 512 * 1024,
                sourceURLCount: 2, environment: cellEnv))
        XCTAssertFalse(
            LocalHLSBridge.shouldSessionAvoidSlowStartupHost(
                path: "/media/video/segment-0.m4s", elapsedMilliseconds: 2_300, bytes: 512 * 1024,
                sourceURLCount: 2, environment: constrainedEnv))
        XCTAssertFalse(
            LocalHLSBridge.shouldSessionAvoidSlowStartupHost(
                path: "/media/video/init.mp4", elapsedMilliseconds: 1_500, bytes: 1_024,
                sourceURLCount: 2, environment: lowPowerCellEnv))
    }

    func testInitialDanmakuPrefetchDelayUsesStaggeredPostFirstFrameSchedule() {
        let wifiEnv = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let cellEnv = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        XCTAssertEqual(VideoDetailViewModel.initialDanmakuPrefetchDelayNanoseconds(environment: wifiEnv), 80_000_000)
        XCTAssertEqual(VideoDetailViewModel.initialDanmakuPrefetchDelayNanoseconds(environment: cellEnv), 180_000_000)
    }

    func testVideoBackgroundPreloadGatePolicyRequiresUnbufferingHealthyAhead() {
        XCTAssertTrue(
            VideoDetailViewModel.VideoBackgroundPreloadGatePolicy.isBufferHealthy(
                isBuffering: false, bufferAheadSeconds: 3.0))
        XCTAssertFalse(
            VideoDetailViewModel.VideoBackgroundPreloadGatePolicy.isBufferHealthy(
                isBuffering: true, bufferAheadSeconds: 5.0))
        XCTAssertFalse(
            VideoDetailViewModel.VideoBackgroundPreloadGatePolicy.isBufferHealthy(
                isBuffering: false, bufferAheadSeconds: 2.9))
        XCTAssertFalse(
            VideoDetailViewModel.VideoBackgroundPreloadGatePolicy.isBufferHealthy(
                isBuffering: false, bufferAheadSeconds: .nan))
    }

    @MainActor func testSearchPaginationSentinelTriggersWindowAndLastResult() throws {
        let items = try (1...10).map { index -> SearchResultItem in
            let video = try JSONDecoder.bili.decode(
                VideoItem.self, from: Data(#"{"aid":\#(index),"bvid":"BV1Search\#(index)","cid":\#(index),"title":"S\#(index)"}"#.utf8))
            return .video(video)
        }
        let ids = SearchPaginationSentinel.triggerIDs(in: items, window: 4)
        XCTAssertEqual(ids, Set([items[6].id, items[9].id]))
        XCTAssertEqual(SearchPaginationSentinel.triggerIDs(in: Array(items.prefix(1)), window: 4), Set([items[0].id]))
        XCTAssertTrue(SearchPaginationSentinel.triggerIDs(in: [], window: 4).isEmpty)
    }

    func testStandbyIdentityIgnoresCDNMirrorAndQueryTokenChanges() {
        let videoA = URL(string: "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/12/34/1234567890-1-30080.m4s?deadline=111&upsig=aaa")!
        let videoB = URL(string: "https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/12/34/1234567890-1-30080.m4s?deadline=222&upsig=bbb")!
        let audioA = URL(string: "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/12/34/1234567890-1-30280.m4s?deadline=111")!
        let audioB = URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/12/34/1234567890-1-30280.m4s?deadline=999")!

        let variantA = PlayVariant(
            quality: 80, title: "1080P", videoURL: videoA, audioURL: audioA,
            videoStream: nil, audioStream: nil, codec: "avc1", resolution: "1920x1080",
            frameRate: "30", bandwidth: 3_000_000, isHDR: false, badge: nil)
        let variantB = PlayVariant(
            quality: 80, title: "1080P", videoURL: videoB, audioURL: audioB,
            videoStream: nil, audioStream: nil, codec: "avc1", resolution: "1920x1080",
            frameRate: "30", bandwidth: 3_000_000, isHDR: false, badge: nil)
        let variantLowerQ = PlayVariant(
            quality: 64, title: "720P", videoURL: videoB, audioURL: audioB,
            videoStream: nil, audioStream: nil, codec: "avc1", resolution: "1280x720",
            frameRate: "30", bandwidth: 1_500_000, isHDR: false, badge: nil)

        let idA = VideoPlaybackStandbyPool.standbyIdentity(
            bvid: "BV1match", cid: 1001, variant: variantA, cdnPreference: .automatic)
        let idB = VideoPlaybackStandbyPool.standbyIdentity(
            bvid: "BV1match", cid: 1001, variant: variantB, cdnPreference: .automatic)
        let idLowerQ = VideoPlaybackStandbyPool.standbyIdentity(
            bvid: "BV1match", cid: 1001, variant: variantLowerQ, cdnPreference: .automatic)

        XCTAssertEqual(idA, idB)
        XCTAssertNotEqual(idA, idLowerQ)
    }

    func testVideoFirstSegmentPrefetchMatchesStreamingBoundary() {
        let wifiEnv = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false,
            isThermallyConstrained: false, thermalPressure: .nominal)
        XCTAssertTrue(
            HLSStartupFirstSegmentPrefetchPolicy.shouldPrefetchFirstSegment(
                range: HTTPByteRange(start: 0, endInclusive: 512 * 1024 - 1),
                isVideo: true, environment: wifiEnv))
        XCTAssertFalse(
            HLSStartupFirstSegmentPrefetchPolicy.shouldPrefetchFirstSegment(
                range: HTTPByteRange(start: 0, endInclusive: 512 * 1024),
                isVideo: true, environment: wifiEnv))
    }

    func testDynamicVisibleDetailPrewarmPolicyBoundsAndDedup() {
        let wifiEnv = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let cellEnv = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let constrainedEnv = PlaybackEnvironment(
            networkClass: .constrained, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let lowPowerCellEnv = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: true, isThermallyConstrained: false,
            thermalPressure: .nominal)

        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.maxPrewarmedCount(for: wifiEnv), 48)
        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.maxPrewarmedCount(for: cellEnv), 24)
        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.maxPrewarmedCount(for: constrainedEnv), 0)
        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.maxPrewarmedCount(for: lowPowerCellEnv), 0)
        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.debounceNanoseconds(for: wifiEnv), 160_000_000)
        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.debounceNanoseconds(for: cellEnv), 200_000_000)

        XCTAssertTrue(
            DynamicVisibleDetailPrewarmPolicy.shouldAllowPrewarm(
                bvid: "BV1dyn1", alreadyRequested: [], prewarmedCount: 0, environment: wifiEnv))
        XCTAssertFalse(
            DynamicVisibleDetailPrewarmPolicy.shouldAllowPrewarm(
                bvid: "BV1dyn1", alreadyRequested: ["BV1dyn1"], prewarmedCount: 1, environment: wifiEnv))
        XCTAssertFalse(
            DynamicVisibleDetailPrewarmPolicy.shouldAllowPrewarm(
                bvid: "BV1dyn2", alreadyRequested: [], prewarmedCount: DynamicVisibleDetailPrewarmPolicy.maxPrewarmedPerFeed,
                environment: wifiEnv))
        XCTAssertTrue(
            DynamicVisibleDetailPrewarmPolicy.shouldAllowPrewarm(
                bvid: "BV1dynCellOk", alreadyRequested: [], prewarmedCount: 23, environment: cellEnv))
        XCTAssertFalse(
            DynamicVisibleDetailPrewarmPolicy.shouldAllowPrewarm(
                bvid: "BV1dynCellCap", alreadyRequested: [], prewarmedCount: 24, environment: cellEnv))
        XCTAssertFalse(
            DynamicVisibleDetailPrewarmPolicy.shouldAllowPrewarm(
                bvid: "BV1dynConstrained", alreadyRequested: [], prewarmedCount: 0, environment: constrainedEnv))
        XCTAssertFalse(
            DynamicVisibleDetailPrewarmPolicy.shouldAllowPrewarm(
                bvid: "BV1dynLowPower", alreadyRequested: [], prewarmedCount: 0, environment: lowPowerCellEnv))
        XCTAssertFalse(
            DynamicVisibleDetailPrewarmPolicy.shouldAllowPrewarm(
                bvid: "av12345", alreadyRequested: [], prewarmedCount: 0, environment: wifiEnv))
    }

    func testDynamicVisibleDetailPrewarmPolicyExtractsDirectAndForwardedBVID() throws {
        let directJSON = """
            {"id_str":"1","type":"DYNAMIC_TYPE_AV","modules":{"module_dynamic":{"major":{"type":"MAJOR_TYPE_ARCHIVE","archive":{"bvid":"BV1direct123","title":"Direct"}}}}}
            """
        let forwardJSON = """
            {"id_str":"2","type":"DYNAMIC_TYPE_FORWARD","modules":{"module_dynamic":{"desc":{"text":"repost"}}},"orig":{"id_str":"9","type":"DYNAMIC_TYPE_AV","modules":{"module_dynamic":{"major":{"type":"MAJOR_TYPE_ARCHIVE","archive":{"bvid":"BV1orig456","title":"Orig"}}}}}}
            """
        let textOnlyJSON = """
            {"id_str":"3","type":"DYNAMIC_TYPE_WORD","modules":{"module_dynamic":{"desc":{"text":"hello"}}}}
            """
        let directItem = try JSONDecoder.bili.decode(DynamicFeedItem.self, from: Data(directJSON.utf8))
        let forwardItem = try JSONDecoder.bili.decode(DynamicFeedItem.self, from: Data(forwardJSON.utf8))
        let textOnlyItem = try JSONDecoder.bili.decode(DynamicFeedItem.self, from: Data(textOnlyJSON.utf8))

        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.videoBVID(for: directItem), "BV1direct123")
        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.videoBVID(for: forwardItem), "BV1orig456")
        XCTAssertNil(DynamicVisibleDetailPrewarmPolicy.videoBVID(for: textOnlyItem))
    }

    func testLocalHLSSharedListenerRecoveryAndBackgroundLifecycle() async throws {
        // Start from a clean hub state with zero active sessions.
        await LocalHLSBridge.resetSharedProxyListener(reason: "unit-test-init")
        let port1 = try await LocalHLSBridge.ensureSharedProxyListeningPort()
        XCTAssertTrue(LocalHLSBridge.isLoopbackPortAcceptingConnections(port1))

        // Backgrounding with zero active sessions tears down the listener and marks probe.
        LocalHLSBridge.handleAppDidEnterBackground()
        try await Task.sleep(nanoseconds: 150_000_000)
        let bgSnapshot = LocalHLSBridge.sharedProxyListenerSnapshot()
        XCTAssertNil(bgSnapshot.port)
        XCTAssertEqual(bgSnapshot.sessionCount, 0)
        XCTAssertFalse(LocalHLSBridge.isLoopbackPortAcceptingConnections(port1))

        // Re-acquiring binds a live port again.
        let port2 = try await LocalHLSBridge.ensureSharedProxyListeningPort()
        XCTAssertTrue(LocalHLSBridge.isLoopbackPortAcceptingConnections(port2))

        // Active sessions must keep the listener alive across background transitions (for background audio / PiP).
        let dummyURL = URL(string: "https://example.invalid/media.m4s")!
        let videoRendition = HLSRendition(
            sourceURL: dummyURL, fallbackSourceURLs: [], mediaType: .video, quality: 80,
            initialization: HTTPByteRange(start: 0, endInclusive: 15), initializationData: Data(repeating: 0, count: 16),
            references: [], targetDuration: 2, bandwidth: 1_000_000, codec: "avc1.640028",
            mediaTimeOffset: 0, baseMediaDecodeTimeOffsetTicks: 0, dynamicRange: .sdr,
            dolbyVisionConfiguration: nil, videoColorInformation: nil, hlsBaseLayerCodec: nil,
            dimensions: CGSize(width: 1920, height: 1080), frameRate: 30)
        let audioRendition = HLSRendition(
            sourceURL: dummyURL, fallbackSourceURLs: [], mediaType: .audio, quality: nil,
            initialization: HTTPByteRange(start: 0, endInclusive: 15), initializationData: Data(repeating: 0, count: 16),
            references: [], targetDuration: 2, bandwidth: 128_000, codec: "mp4a.40.2",
            mediaTimeOffset: 0, baseMediaDecodeTimeOffsetTicks: 0, dynamicRange: .sdr,
            dolbyVisionConfiguration: nil, videoColorInformation: nil, hlsBaseLayerCodec: nil,
            dimensions: nil, frameRate: nil)
        let plan = HLSBridgeRoutePlan(
            videoRenditions: [videoRendition], audioRendition: audioRendition, masterPlaylistVersion: 7)
        let activeBridge = try await LocalHLSBridge.makeForTesting(from: plan)
        let activePort = try await LocalHLSBridge.ensureSharedProxyListeningPort()
        LocalHLSBridge.handleAppDidEnterBackground()
        try await Task.sleep(nanoseconds: 150_000_000)
        let activeBgSnapshot = LocalHLSBridge.sharedProxyListenerSnapshot()
        XCTAssertEqual(activeBgSnapshot.port, activePort)
        XCTAssertGreaterThanOrEqual(activeBgSnapshot.sessionCount, 1)
        XCTAssertTrue(activeBgSnapshot.needsProbe)
        XCTAssertTrue(LocalHLSBridge.isLoopbackPortAcceptingConnections(activePort))

        // After stopping the active session, explicit reset clears the port and subsequent acquisition recovers.
        activeBridge.stop()
        try await Task.sleep(nanoseconds: 150_000_000)
        await LocalHLSBridge.resetSharedProxyListener(reason: "unit-test-reset")
        let resetSnapshot = LocalHLSBridge.sharedProxyListenerSnapshot()
        XCTAssertNil(resetSnapshot.port)

        let port3 = try await LocalHLSBridge.ensureSharedProxyListeningPort()
        XCTAssertTrue(LocalHLSBridge.isLoopbackPortAcceptingConnections(port3))
    }

    func testVideoPlaybackStandbySelectDefaultVariantMatchesDetailCodecAndFallback() throws {
        let json = """
        {
          "quality": 116,
          "accept_quality": [116, 80, 64],
          "accept_description": ["1080P60", "1080P", "720P"],
          "dash": {
            "duration": 180,
            "video": [
              {"id": 116, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/90/44/1528494490/1528494490-1-30116.m4s", "bandwidth": 6000000, "codecs": "hev1.1.6.L120.90", "codecid": 12, "frameRate": "60"},
              {"id": 80, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/90/44/1528494490/1528494490-1-30080.m4s", "bandwidth": 3000000, "codecs": "avc1.640028", "codecid": 7, "frameRate": "30"},
              {"id": 80, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/90/44/1528494490/1528494490-1-30080-hevc.m4s", "bandwidth": 2600000, "codecs": "hev1.1.6.L120.90", "codecid": 12, "frameRate": "30"},
              {"id": 64, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/90/44/1528494490/1528494490-1-30064.m4s", "bandwidth": 1500000, "codecs": "avc1.64001F", "codecid": 7, "frameRate": "30"}
            ],
            "audio": [
              {"id": 30280, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/90/44/1528494490/1528494490-1-30280.m4s", "backupUrl": ["https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/90/44/1528494490/1528494490-1-30280.m4s"], "bandwidth": 192000, "codecs": "mp4a.40.2"}
            ]
          }
        }
        """
        let data = try JSONDecoder.bili.decode(PlayURLData.self, from: Data(json.utf8))
        let wifiEnv = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)

        // When preferred quality 112 is absent while 116 is present, Standby must step down to 80 (not jump up to 116).
        let selectedHEVC = VideoPlaybackStandbyPool.selectDefaultVariant(
            from: data, preferredQuality: 112, cdnPreference: .automatic,
            codecPreference: .fallbackWithoutAV1, requiresHardwareDecode: false, prefersBackupAudioURL: false,
            environment: wifiEnv)
        XCTAssertEqual(selectedHEVC?.quality, 80)
        XCTAssertEqual(selectedHEVC?.videoStream?.codecid, 12)

        // Nil preferredQuality falls back to LibraryStore.defaultPreferredVideoQuality (112 -> 80) matching Detail.
        let selectedDefault = VideoPlaybackStandbyPool.selectDefaultVariant(
            from: data, preferredQuality: nil, cdnPreference: .automatic,
            codecPreference: .fallbackWithoutAV1, requiresHardwareDecode: false, prefersBackupAudioURL: false,
            environment: wifiEnv)
        XCTAssertEqual(selectedDefault?.quality, 80)
        XCTAssertEqual(selectedDefault?.videoStream?.codecid, 12)

        // Explicit H.264 preference & backup audio URL must propagate into Standby variant identity.
        let selectedAVCBackup = VideoPlaybackStandbyPool.selectDefaultVariant(
            from: data, preferredQuality: 80, cdnPreference: .automatic,
            codecPreference: .forceH264, requiresHardwareDecode: false, prefersBackupAudioURL: true,
            environment: wifiEnv)
        XCTAssertEqual(selectedAVCBackup?.quality, 80)
        XCTAssertEqual(selectedAVCBackup?.videoStream?.codecid, 7)
        XCTAssertEqual(
            selectedAVCBackup?.audioURL?.host,
            "upos-sz-mirrorhw.bilivideo.com")

        // Verify standbyIdentity matches VideoDetailViewModel's own playVariants + sortedPlayVariants + preferredPlayableVariant.
        let detailVariants = VideoDetailViewModel.sortedPlayVariants(
            data.playVariants(
                cdnPreference: .automatic, codecPreference: .fallbackWithoutAV1,
                requiresHardwareDecode: false, prefersBackupAudioURL: false),
            shouldPreferEfficientVideo: false
        ).filter(\.isPlayable)
        let detailSelected = VideoDetailViewModel.preferredPlayableVariant(in: detailVariants, preferredQuality: 112)
        XCTAssertNotNil(selectedHEVC)
        XCTAssertNotNil(detailSelected)
        if let selectedHEVC, let detailSelected {
            XCTAssertEqual(
                VideoPlaybackStandbyPool.standbyIdentity(
                    bvid: "BV1align", cid: 1528494490, variant: selectedHEVC, cdnPreference: .automatic),
                VideoPlaybackStandbyPool.standbyIdentity(
                    bvid: "BV1align", cid: 1528494490, variant: detailSelected, cdnPreference: .automatic))
        }
    }

    func testDynamicVisiblePlayURLAndRoutePlanPrewarmPolicyBounds() {
        let wifiEnv = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let cellEnv = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let constrainedEnv = PlaybackEnvironment(
            networkClass: .constrained, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)

        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.maxVisiblePlayURLPrewarmedCount(for: wifiEnv), 36)
        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.maxVisiblePlayURLPrewarmedCount(for: cellEnv), 20)
        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.maxVisiblePlayURLPrewarmedCount(for: constrainedEnv), 0)

        XCTAssertTrue(
            DynamicVisibleDetailPrewarmPolicy.shouldAllowVisiblePlayURLPrewarm(
                bvid: "BV1vis1", alreadyPrewarmed: [], prewarmedCount: 0, warmedInCurrentStop: 0, environment: wifiEnv))
        XCTAssertTrue(
            DynamicVisibleDetailPrewarmPolicy.shouldAllowVisiblePlayURLPrewarm(
                bvid: "BV1vis2", alreadyPrewarmed: ["BV1vis1"], prewarmedCount: 1, warmedInCurrentStop: 1,
                environment: wifiEnv))
        XCTAssertTrue(
            DynamicVisibleDetailPrewarmPolicy.shouldAllowVisiblePlayURLPrewarm(
                bvid: "BV1vis3", alreadyPrewarmed: ["BV1vis1", "BV1vis2"], prewarmedCount: 2, warmedInCurrentStop: 2,
                environment: wifiEnv))
        XCTAssertFalse(
            DynamicVisibleDetailPrewarmPolicy.shouldAllowVisiblePlayURLPrewarm(
                bvid: "BV1vis7", alreadyPrewarmed: ["BV1vis1", "BV1vis2", "BV1vis3", "BV1vis4", "BV1vis5", "BV1vis6"],
                prewarmedCount: 6, warmedInCurrentStop: 6, environment: wifiEnv))
        XCTAssertFalse(
            DynamicVisibleDetailPrewarmPolicy.shouldAllowVisiblePlayURLPrewarm(
                bvid: "BV1visCap", alreadyPrewarmed: [], prewarmedCount: 36, warmedInCurrentStop: 0,
                environment: wifiEnv))
        XCTAssertTrue(
            DynamicVisibleDetailPrewarmPolicy.shouldAllowVisiblePlayURLPrewarm(
                bvid: "BV1visCell", alreadyPrewarmed: [], prewarmedCount: 0, warmedInCurrentStop: 0,
                environment: cellEnv))
        XCTAssertFalse(
            DynamicVisibleDetailPrewarmPolicy.shouldAllowVisiblePlayURLPrewarm(
                bvid: "BV1visCellCap", alreadyPrewarmed: [], prewarmedCount: 20, warmedInCurrentStop: 0,
                environment: cellEnv))
        XCTAssertFalse(
            DynamicVisibleDetailPrewarmPolicy.shouldAllowVisiblePlayURLPrewarm(
                bvid: "BV1visConstrained", alreadyPrewarmed: [], prewarmedCount: 0, warmedInCurrentStop: 0,
                environment: constrainedEnv))

        XCTAssertTrue(
            DynamicVisibleDetailPrewarmPolicy.shouldWarmRoutePlanForVisibleCard(
                routePlanWarmedCount: 0, warmedInCurrentStop: 0, environment: wifiEnv))
        XCTAssertTrue(
            DynamicVisibleDetailPrewarmPolicy.shouldWarmRoutePlanForVisibleCard(
                routePlanWarmedCount: 23, warmedInCurrentStop: 3, environment: wifiEnv))
        XCTAssertFalse(
            DynamicVisibleDetailPrewarmPolicy.shouldWarmRoutePlanForVisibleCard(
                routePlanWarmedCount: 0, warmedInCurrentStop: 4, environment: wifiEnv))
        XCTAssertFalse(
            DynamicVisibleDetailPrewarmPolicy.shouldWarmRoutePlanForVisibleCard(
                routePlanWarmedCount: 24, warmedInCurrentStop: 0, environment: wifiEnv))
        XCTAssertTrue(
            DynamicVisibleDetailPrewarmPolicy.shouldWarmRoutePlanForVisibleCard(
                routePlanWarmedCount: 0, warmedInCurrentStop: 0, environment: cellEnv))
        XCTAssertTrue(
            DynamicVisibleDetailPrewarmPolicy.shouldWarmRoutePlanForVisibleCard(
                routePlanWarmedCount: 19, warmedInCurrentStop: 3, environment: cellEnv))
        XCTAssertFalse(
            DynamicVisibleDetailPrewarmPolicy.shouldWarmRoutePlanForVisibleCard(
                routePlanWarmedCount: 0, warmedInCurrentStop: 4, environment: cellEnv))
        XCTAssertFalse(
            DynamicVisibleDetailPrewarmPolicy.shouldWarmRoutePlanForVisibleCard(
                routePlanWarmedCount: 20, warmedInCurrentStop: 0, environment: cellEnv))
        XCTAssertFalse(
            DynamicVisibleDetailPrewarmPolicy.shouldWarmRoutePlanForVisibleCard(
                routePlanWarmedCount: 0, warmedInCurrentStop: 0, environment: constrainedEnv))
    }

    func testPlayURLDataInferredCIDFromStreamURLsAndWebPageFastStartFilter() throws {
        let uposURL = URL(
            string: "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/90/44/1528494490/1528494490-1-30080.m4s?os=cos")!
        let nb3URL = URL(
            string: "https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/90/44/1528494490/1528494490_nb3-1-30080.m4s")!
        let mcdnURL = URL(string: "https://123.45.67.89.szbdyd.com/v1/resource/1528494490-1-30080.m4s?e=1900000000")!
        let genericURL = URL(string: "https://cdn.example.com/upgcxcode/01/v.m4s")!

        XCTAssertEqual(PlayURLData.inferredCID(fromStreamURL: uposURL), 1528494490)
        XCTAssertEqual(PlayURLData.inferredCID(fromStreamURL: nb3URL), 1528494490)
        XCTAssertEqual(PlayURLData.inferredCID(fromStreamURL: mcdnURL), 1528494490)
        XCTAssertNil(PlayURLData.inferredCID(fromStreamURL: genericURL))

        let max80JSON = """
        {
          "quality": 80,
          "accept_quality": [80, 64],
          "accept_description": ["1080P", "720P"],
          "dash": {
            "duration": 120,
            "video": [
              {"id": 80, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/90/44/1528494490/1528494490-1-30080.m4s", "bandwidth": 3000000, "codecs": "avc1.640028", "codecid": 7, "frameRate": "30"}
            ],
            "audio": [
              {"id": 30280, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/90/44/1528494490/1528494490-1-30280.m4s", "bandwidth": 192000, "codecs": "mp4a.40.2"}
            ]
          }
        }
        """
        let max80Data = try JSONDecoder.bili.decode(PlayURLData.self, from: Data(max80JSON.utf8))
        XCTAssertEqual(max80Data.inferredCIDFromStreamURLs, 1528494490)

        let wifiEnv = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let accepted = VideoDetailViewModel.acceptableWebPageFastStartCandidate(
            from: max80Data, preferredQuality: 112, cdnPreference: .automatic,
            codecPreference: .fallbackWithoutAV1, requiresHardwareDecode: false, prefersBackupAudioURL: false,
            environment: wifiEnv)
        XCTAssertEqual(accepted?.inferredCID, 1528494490)

        // When 112 is advertised but webpage only returned 80, reject fast-start so PlayURL can fetch 112.
        let degradedJSON = """
        {
          "quality": 80,
          "accept_quality": [112, 80, 64],
          "accept_description": ["1080P+", "1080P", "720P"],
          "dash": {
            "duration": 120,
            "video": [
              {"id": 80, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/90/44/1528494490/1528494490-1-30080.m4s", "bandwidth": 3000000, "codecs": "avc1.640028", "codecid": 7, "frameRate": "30"}
            ],
            "audio": [
              {"id": 30280, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/90/44/1528494490/1528494490-1-30280.m4s", "bandwidth": 192000, "codecs": "mp4a.40.2"}
            ]
          }
        }
        """
        let degradedData = try JSONDecoder.bili.decode(PlayURLData.self, from: Data(degradedJSON.utf8))
        XCTAssertNil(
            VideoDetailViewModel.acceptableWebPageFastStartCandidate(
                from: degradedData, preferredQuality: 112, cdnPreference: .automatic,
                codecPreference: .fallbackWithoutAV1, requiresHardwareDecode: false, prefersBackupAudioURL: false,
                environment: wifiEnv))

        // Conflicting CIDs across video and audio streams must return nil.
        let conflictingJSON = """
        {
          "quality": 80,
          "accept_quality": [80],
          "dash": {
            "video": [
              {"id": 80, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/90/44/1528494490/1528494490-1-30080.m4s", "codecs": "avc1.640028", "codecid": 7}
            ],
            "audio": [
              {"id": 30280, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/90/44/1528494491/1528494491-1-30280.m4s", "codecs": "mp4a.40.2"}
            ]
          }
        }
        """
        let conflictingData = try JSONDecoder.bili.decode(PlayURLData.self, from: Data(conflictingJSON.utf8))
        XCTAssertNil(conflictingData.inferredCIDFromStreamURLs)
    }

    func testSteadyStateBufferCushionAndPlaybackStartPolicyPreventPeriodicStalling() {
        let wifi = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
        let cellular = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let constrained = PlaybackEnvironment(
            networkClass: .constrained, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)

        // Startup buffer stays ultra-low for fast first frame, while steady-state covers 2–3 DASH segments.
        XCTAssertLessThanOrEqual(wifi.startupForwardBufferDuration, 0.1)
        XCTAssertGreaterThanOrEqual(wifi.separatedTrackForwardBufferDuration, 10.0)
        XCTAssertGreaterThanOrEqual(cellular.separatedTrackForwardBufferDuration, 6.0)
        XCTAssertGreaterThanOrEqual(constrained.separatedTrackForwardBufferDuration, 3.0)
        XCTAssertGreaterThan(wifi.highRateForwardBufferDuration, wifi.separatedTrackForwardBufferDuration)

        // Steady-state VOD must honor `automaticallyWaitsToMinimizeStalling` (not call `playImmediately`),
        // while initial startup fast-start still uses immediate playback for low TTFF.
        XCTAssertTrue(
            AVPlayerHLSBridgeEngine.usesImmediatePlaybackStart(
                isDirectLiveHLS: false, isLiveStream: false, isStartupFastStartActive: true))
        XCTAssertFalse(
            AVPlayerHLSBridgeEngine.usesImmediatePlaybackStart(
                isDirectLiveHLS: false, isLiveStream: false, isStartupFastStartActive: false))
        XCTAssertTrue(
            AVPlayerHLSBridgeEngine.usesImmediatePlaybackStart(
                isDirectLiveHLS: true, isLiveStream: true, isStartupFastStartActive: true))
        XCTAssertFalse(
            AVPlayerHLSBridgeEngine.usesImmediatePlaybackStart(
                isDirectLiveHLS: true, isLiveStream: true, isStartupFastStartActive: false))

        // Single-variant local HLS bridge must not impose an artificial peak-bitrate cap on VBR segments.
        XCTAssertFalse(AVPlayerHLSBridgeEngine.shouldApplyAutomaticPeakBitRateCap(usesLocalHLSBridge: true))
        XCTAssertTrue(AVPlayerHLSBridgeEngine.shouldApplyAutomaticPeakBitRateCap(usesLocalHLSBridge: false))

        // Dynamic visible prewarm keeps bounded per-stop burst & spacing to avoid API throttling.
        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.maxDetailPrewarmPerStop, 6)
        XCTAssertGreaterThanOrEqual(DynamicVisibleDetailPrewarmPolicy.visiblePrewarmStepSpacingNanoseconds, 50_000_000)
    }

    func testAwaitCancellableDoesNotBlockTaskGroupOnHungUnstructuredTask() async {
        // An unstructured shared Task sleeping 10s must NEVER stall a `withTaskGroup`
        // once a sibling wins and `group.cancelAll()` runs.
        let hungSharedTask = Task<String, Error> {
            try await Task.sleep(nanoseconds: 10_000_000_000)
            return "hung"
        }
        defer { hungSharedTask.cancel() }

        let fastSharedTask = Task<String?, Never> {
            try? await Task.sleep(nanoseconds: 15_000_000)
            return "fast"
        }
        defer { fastSharedTask.cancel() }

        let startedAt = CACurrentMediaTime()
        let winner: String? = await withTaskGroup(of: String?.self) { group in
            group.addTask {
                try? await PendingTaskDeadline.awaitCancellable(hungSharedTask)
            }
            group.addTask {
                await PendingTaskDeadline.awaitCancellable(fastSharedTask) ?? nil
            }
            for await value in group {
                if let value {
                    group.cancelAll()
                    return value
                }
            }
            return nil
        }
        let elapsedSeconds = CACurrentMediaTime() - startedAt
        XCTAssertEqual(winner, "fast")
        XCTAssertLessThan(elapsedSeconds, 0.5, "withTaskGroup must return immediately after fast winner without waiting for hung unstructured task")
    }

    func testStartupWarmRangesSkipLargeVideoSeg0ToAvoidStreamingSelfContention() {
        let wifi = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
        let initRange = HTTPByteRange(start: 0, endInclusive: 1023)
        let largeVideoSeg0 = SIDXParser.Reference(
            range: HTTPByteRange(start: 1024, endInclusive: 1024 + 2 * 1024 * 1024 - 1),
            duration: 4.0, startTime: 0, startTimeTicks: 0, timescale: 90_000)
        let smallVideoSeg0 = SIDXParser.Reference(
            range: HTTPByteRange(start: 1024, endInclusive: 1024 + 256 * 1024 - 1),
            duration: 4.0, startTime: 0, startTimeTicks: 0, timescale: 90_000)
        let audioSeg0 = SIDXParser.Reference(
            range: HTTPByteRange(start: 1024, endInclusive: 1024 + 128 * 1024 - 1),
            duration: 4.0, startTime: 0, startTimeTicks: 0, timescale: 48_000)

        // Video seg-0 > 512 KiB is already handled by streaming prefetch; warming it in VideoRangeCache would
        // double-download the same multi-MB range on the same CDN host during Prepare -> FirstFrame.
        XCTAssertEqual(
            LocalHLSBridge.startupWarmRanges(
                initialization: initRange, references: [largeVideoSeg0], isVideo: true, environment: wifi),
            [initRange])
        XCTAssertEqual(
            LocalHLSBridge.startupWarmRanges(
                initialization: initRange, references: [smallVideoSeg0], isVideo: true, environment: wifi),
            [initRange, smallVideoSeg0.range])
        XCTAssertEqual(
            LocalHLSBridge.startupWarmRanges(
                initialization: initRange, references: [audioSeg0], isVideo: false, environment: wifi),
            [initRange, audioSeg0.range])
    }

    func testPendingPlayURLJoinGraceExceedsTypicalWifiRTT() {
        let wifi = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
        let unknown = PlaybackEnvironment(
            networkClass: .unknown, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
        let cellular = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)

        let constrained = PlaybackEnvironment(
            networkClass: .constrained, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)

        XCTAssertGreaterThan(wifi.preferredPendingPlayURLJoinGrace, wifi.preferredPlayURLStartupGrace)
        XCTAssertGreaterThanOrEqual(wifi.preferredPendingPlayURLJoinGrace, 400_000_000)
        XCTAssertGreaterThanOrEqual(unknown.preferredPendingPlayURLJoinGrace, 250_000_000)
        XCTAssertGreaterThanOrEqual(cellular.preferredPendingPlayURLJoinGrace, 500_000_000)
        XCTAssertLessThan(constrained.preferredPendingPlayURLJoinGrace, cellular.preferredPendingPlayURLJoinGrace)
    }

    @MainActor func testPreSurfaceVODPrepareStartsImmediatelyAndActivatesOnAttachSurface() async throws {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        defer { coordinator.stopActivePlayback() }

        let engine = PlayerLifecycleEngineSpy(isPlaying: false)
        engine.hasMedia = false
        let player = PlayerStateViewModel(
            videoURL: URL(string: "https://example.com/video.m4s"),
            audioURL: URL(string: "https://example.com/audio.m4s"),
            title: "Pre-surface VOD prepare",
            referer: "https://www.bilibili.com/video/BV1PreSurf001",
            metricsID: "BV1PreSurf001",
            engine: engine)
        defer { player.stop() }

        // Calling play() before surfaceView attaches must immediately start engine.prepare() with audio muted.
        player.play()
        for _ in 0..<40 where engine.prepareCallCount == 0 {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(engine.prepareCallCount, 1)
        XCTAssertTrue(engine.hasMedia)
        XCTAssertEqual(engine.playCallCount, 0, "Must not invoke engine.play() before surfaceView mounts")
        XCTAssertEqual(engine.temporaryAudioSuppressionValues.first, true)

        // Once surface attaches, already-prepared VOD activates synchronously without waiting for an extra Task.yield().
        let surface = VideoSurfaceContainerView()
        defer { withExtendedLifetime(surface) {} }
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        XCTAssertEqual(engine.playCallCount, 1, "Prepared VOD must activate immediately on attachSurface")
    }

    @MainActor func testStandbyPoolHasReusableEntryAndResolveStartupPlayURLCacheHit() async throws {
        let pool = VideoPlaybackStandbyPool(entryTTL: 10)
        let variant = PlayVariant(
            quality: 80, title: "1080P",
            videoURL: URL(string: "https://cdn.example.com/v80.m4s"),
            audioURL: URL(string: "https://cdn.example.com/a.m4s"),
            videoStream: nil, audioStream: nil,
            codec: "av01", resolution: "1920x1080", frameRate: "30",
            bandwidth: 2_000_000, isHDR: false, badge: nil)
        let player = PlayerStateViewModel(
            videoURL: variant.videoURL, audioURL: variant.audioURL, title: "Reusable",
            referer: "https://www.bilibili.com/video/BV1Reuse001")
        defer { pool.clear(reason: "testCleanup") }

        XCTAssertFalse(pool.hasReusableEntry(bvid: "BV1Reuse001", cid: 42))
        pool.storeForTesting(
            bvid: "BV1Reuse001", cid: 42, variant: variant, cdnPreference: .automatic,
            playerViewModel: player, createdAt: 100)
        XCTAssertTrue(pool.hasReusableEntry(bvid: "BV1Reuse001", cid: 42, now: 105))
        XCTAssertFalse(pool.hasReusableEntry(bvid: "BV1Reuse001", cid: 99, now: 105))
        XCTAssertFalse(pool.hasReusableEntry(bvid: "BV1Reuse001", cid: 42, now: 112))

        // Consolidated VideoPreloadCenter.resolveStartupPlayURL hits exact cache in a single actor call.
        let center = VideoPreloadCenter()
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(#"{"aid":77,"bvid":"BV1Resolve01","cid":7701,"title":"Resolve Test"}"#.utf8))
        let playJSON = """
        {
          "quality": 80,
          "accept_quality": [80],
          "accept_description": ["1080P"],
          "dash": {
            "duration": 120,
            "video": [{"id": 80, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/v.m4s", "bandwidth": 3000000, "codecs": "avc1.640028", "codecid": 7, "frameRate": "30"}],
            "audio": [{"id": 30280, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/a.m4s", "bandwidth": 192000, "codecs": "mp4a.40.2"}]
          }
        }
        """
        let playData = try JSONDecoder.bili.decode(PlayURLData.self, from: Data(playJSON.utf8))
        await center.store(
            playData, bvid: "BV1Resolve01", cid: 7701, page: nil, preferredQuality: 80,
            targetPreferredQuality: 80, cdnPreference: .automatic, warmsMedia: false)
        let lookup = await center.resolveStartupPlayURL(
            for: video, cid: 7701, page: nil, preferredQuality: 80, targetPreferredQuality: 80,
            cdnPreference: .automatic, waitsForPending: true, maximumPendingWait: 100_000_000)
        XCTAssertEqual(lookup.primary?.kind, .cache)
        XCTAssertEqual(lookup.primary?.data.quality, 80)
    }

    func testStandbyPromotionPreservesLargeBufferOnlyWhenPreparedAndReadyOrBuffered() {
        // Promoted mid-prepare (no item yet) or cold (not ready or <0.5s buffered, even if AVPlayerItem
        // already reported readyToPlay from init/sidx alone) must drop back to fast 0.06s startup buffer.
        XCTAssertFalse(
            AVPlayerHLSBridgeEngine.preservesStandbyBufferOnPromotion(
                hasPreparedItem: false, isItemReady: false, bufferedAheadSeconds: 0))
        XCTAssertFalse(
            AVPlayerHLSBridgeEngine.preservesStandbyBufferOnPromotion(
                hasPreparedItem: true, isItemReady: false, bufferedAheadSeconds: 0.2))
        XCTAssertFalse(
            AVPlayerHLSBridgeEngine.preservesStandbyBufferOnPromotion(
                hasPreparedItem: true, isItemReady: true, bufferedAheadSeconds: 0))
        // Only when standby actually buffered >=0.5s of media ahead does promotion preserve the 2.0s cushion.
        XCTAssertTrue(
            AVPlayerHLSBridgeEngine.preservesStandbyBufferOnPromotion(
                hasPreparedItem: true, isItemReady: true, bufferedAheadSeconds: 0.8))
        XCTAssertTrue(
            AVPlayerHLSBridgeEngine.preservesStandbyBufferOnPromotion(
                hasPreparedItem: true, isItemReady: false, bufferedAheadSeconds: 0.8))
    }

    @MainActor func testDynamicScheduleResourcePrefetchDoesNotPoisonVisiblePrewarmBeforeDispatch() throws {
        let session = SessionStore()
        let library = LibraryStore()
        let api = BiliAPIClient(
            sessionStore: session, libraryStore: library,
            homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore.shared)
        let coordinator = DynamicFeedResourcePrefetchCoordinator(api: api, libraryStore: library)
        defer { coordinator.pauseVisibleDetailPrewarm() }

        let itemJSON = """
        {
          "id_str": "dyn-poison-test-1",
          "type": "DYNAMIC_TYPE_AV",
          "modules": {
            "module_dynamic": {
              "major": {
                "type": "MAJOR_TYPE_ARCHIVE",
                "archive": {
                  "aid": "12345",
                  "bvid": "BV1DynPoison1",
                  "title": "Dynamic Prewarm Poison Regression"
                }
              }
            }
          }
        }
        """
        let item = try JSONDecoder.bili.decode(DynamicFeedItem.self, from: Data(itemJSON.utf8))
        coordinator.scheduleResourcePrefetch(for: [item], initialDelay: 2.0)
        // Before background sleep elapses (e.g., if SWR refresh cancels the task), the BVID must NOT be poisoned
        // in prewarmedDetailBVIDs so visible card prewarm remains eligible.
        XCTAssertEqual(coordinator.debugPrewarmedDetailBVIDCount, 0)
    }

    @MainActor func testVideoDetailLaunchPreheaterClaimExpiryEvictionAndHolderAdoption() throws {
        let session = SessionStore()
        let library = LibraryStore()
        let api = BiliAPIClient(
            sessionStore: session, libraryStore: library,
            homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore.shared)
        let sponsorBlock = SponsorBlockService()
        let preheater = VideoDetailLaunchPreheater(entryTTL: 4.0)
        defer { preheater.clear(reason: "testCleanup") }

        let videoA = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"aid":1001,"bvid":"BV1PreheatA1","cid":11,"title":"Video A"}"#.utf8))
        let videoB = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"aid":1002,"bvid":"BV1PreheatB2","cid":22,"title":"Video B"}"#.utf8))

        XCTAssertEqual(VideoDetailLaunchPreheater.launchKey(for: videoA), "bvid:BV1PreheatA1")

        // Preheating videoA then videoB cleanly invalidates & evicts videoA.
        let vmA = preheater.preheat(
            seedVideo: videoA, api: api, libraryStore: library, sessionStore: session,
            sponsorBlockService: sponsorBlock, startsLoad: false, now: 100)
        let vmB = preheater.preheat(
            seedVideo: videoB, api: api, libraryStore: library, sessionStore: session,
            sponsorBlockService: sponsorBlock, startsLoad: false, now: 101)
        XCTAssertTrue(vmA.isPlaybackInvalidatedForNavigation)
        XCTAssertFalse(vmB.isPlaybackInvalidatedForNavigation)

        // Mismatching claim does not steal vmB; matching claim returns vmB once and empties the slot.
        XCTAssertNil(preheater.claim(for: videoA, now: 102))
        let claimed = preheater.claim(for: videoB, now: 102)
        XCTAssertTrue(claimed === vmB)
        XCTAssertFalse(preheater.hasActiveEntry)
        XCTAssertNil(preheater.claim(for: videoB, now: 102))

        // VideoDetailViewModelHolder synchronously adopts the preheated VM so Frame 0 skips InitialContent.
        let holder = VideoDetailViewModelHolder(preheatedViewModel: claimed)
        XCTAssertTrue(holder.viewModel === vmB)

        // Expired entry returns nil and invalidates the unclaimed VM.
        let vmExpired = preheater.preheat(
            seedVideo: videoA, api: api, libraryStore: library, sessionStore: session,
            sponsorBlockService: sponsorBlock, startsLoad: false, now: 200)
        XCTAssertNil(preheater.claim(for: videoA, now: 205))
        XCTAssertTrue(vmExpired.isPlaybackInvalidatedForNavigation)
    }

    func testCanAcceptCachedPlayURLForStartupAcceptsAuthoritativeLowerQualityAndRejectsDegradedCache() throws {
        // Video genuinely tops out at q112 (accept_quality does NOT advertise 116):
        // when user prefers 116, authoritative q112 cache MUST be accepted instead of triggering a duplicate network RTT.
        let authoritativeQ112JSON = """
        {
          "quality": 112,
          "accept_quality": [112, 80, 64],
          "accept_description": ["1080P+", "1080P", "720P"],
          "dash": {
            "duration": 120,
            "video": [
              {"id": 112, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/v112.m4s", "bandwidth": 4000000, "codecs": "avc1.640028", "codecid": 7, "frameRate": "30"},
              {"id": 80, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/v80.m4s", "bandwidth": 2500000, "codecs": "avc1.640028", "codecid": 7, "frameRate": "30"}
            ],
            "audio": [
              {"id": 30280, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/a.m4s", "bandwidth": 192000, "codecs": "mp4a.40.2"}
            ]
          }
        }
        """
        let authoritativeData = try JSONDecoder.bili.decode(PlayURLData.self, from: Data(authoritativeQ112JSON.utf8))
        let authoritativeVariants = authoritativeData.playVariants(
            cdnPreference: .automatic, codecPreference: .fallbackWithoutAV1,
            requiresHardwareDecode: false, prefersBackupAudioURL: false)
        XCTAssertTrue(
            VideoDetailViewModel.canAcceptCachedPlayURLForStartup(
                data: authoritativeData, variants: authoritativeVariants, requestedQuality: 116))
        XCTAssertFalse(
            VideoDetailViewModel.canAcceptCachedPlayURLForStartup(
                data: authoritativeData, variants: authoritativeVariants, requestedQuality: 116,
                requiresExactRequestedQuality: true))

        // Degraded cache: accept_quality DOES advertise 116, yet dash only contains 80 -> MUST reject and refetch.
        let degradedJSON = """
        {
          "quality": 80,
          "accept_quality": [116, 112, 80],
          "accept_description": ["1080P60", "1080P+", "1080P"],
          "dash": {
            "duration": 120,
            "video": [
              {"id": 80, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/v80.m4s", "bandwidth": 2500000, "codecs": "avc1.640028", "codecid": 7, "frameRate": "30"}
            ],
            "audio": [
              {"id": 30280, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/a.m4s", "bandwidth": 192000, "codecs": "mp4a.40.2"}
            ]
          }
        }
        """
        let degradedData = try JSONDecoder.bili.decode(PlayURLData.self, from: Data(degradedJSON.utf8))
        let degradedVariants = degradedData.playVariants(
            cdnPreference: .automatic, codecPreference: .fallbackWithoutAV1,
            requiresHardwareDecode: false, prefersBackupAudioURL: false)
        XCTAssertFalse(
            VideoDetailViewModel.canAcceptCachedPlayURLForStartup(
                data: degradedData, variants: degradedVariants, requestedQuality: 116))
    }

    func testCachedPlayURLMissingPreferredQualityRespectsAuthoritativeLowerQuality() async throws {
        let center = VideoPreloadCenter()
        let authoritativeJSON = """
        {
          "quality": 112,
          "accept_quality": [112, 80, 64],
          "accept_description": ["1080P+", "1080P", "720P"],
          "dash": {
            "duration": 120,
            "video": [
              {"id": 112, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/v112.m4s", "bandwidth": 4200000, "codecs": "avc1.640028", "codecid": 7, "frameRate": "30"},
              {"id": 80, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/v80.m4s", "bandwidth": 2500000, "codecs": "avc1.640028", "codecid": 7, "frameRate": "30"}
            ],
            "audio": [
              {"id": 30280, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/a.m4s", "bandwidth": 192000, "codecs": "mp4a.40.2"}
            ]
          }
        }
        """
        let authoritativeData = try JSONDecoder.bili.decode(PlayURLData.self, from: Data(authoritativeJSON.utf8))
        await center.store(
            authoritativeData, bvid: "BV1Auth1115", cid: 1115, page: nil, preferredQuality: 116,
            targetPreferredQuality: 116, cdnPreference: .automatic, warmsMedia: false)
        let missesPreferred = await center.cachedPlayURLMissingPreferredQuality(
            for: "BV1Auth1115", cid: 1115, page: nil, preferredQuality: 116)
        XCTAssertFalse(missesPreferred)

        let progressiveJSON = """
        {
          "quality": 64,
          "accept_quality": [64, 32],
          "accept_description": ["720P", "480P"],
          "durl": [
            {"order": 1, "length": 120000, "size": 5000000, "url": "https://upos-sz-mirrorcos.bilivideo.com/v64.mp4"}
          ]
        }
        """
        let progressiveData = try JSONDecoder.bili.decode(PlayURLData.self, from: Data(progressiveJSON.utf8))
        await center.store(
            progressiveData, bvid: "BV1Prog1115", cid: 1116, page: nil, preferredQuality: 116,
            targetPreferredQuality: 116, cdnPreference: .automatic, warmsMedia: false)
        let progressiveMissesPreferred = await center.cachedPlayURLMissingPreferredQuality(
            for: "BV1Prog1115", cid: 1116, page: nil, preferredQuality: 116)
        XCTAssertTrue(progressiveMissesPreferred)
    }

    func testShouldScheduleEarlyPackageWarmupBeforePlayerCreationSkipsImmediateAutoplay() {
        XCTAssertFalse(
            VideoDetailViewModel.shouldScheduleEarlyPackageWarmupBeforePlayerCreation(
                hasReusableStandby: false, willAutoplayImmediately: true))
        XCTAssertFalse(
            VideoDetailViewModel.shouldScheduleEarlyPackageWarmupBeforePlayerCreation(
                hasReusableStandby: true, willAutoplayImmediately: false))
        XCTAssertTrue(
            VideoDetailViewModel.shouldScheduleEarlyPackageWarmupBeforePlayerCreation(
                hasReusableStandby: false, willAutoplayImmediately: false))
    }

    func testCellularMetadataPreloadHedgeDelayAndStartupBufferPolicies() {
        let wifi = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
        let normalCellular = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let lowPowerCellular = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: true, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let constrained = PlaybackEnvironment(
            networkClass: .constrained, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)

        XCTAssertTrue(VideoPreloadCenter.allowsMetadataOnlyPreload(environment: wifi))
        XCTAssertTrue(VideoPreloadCenter.allowsMetadataOnlyPreload(environment: normalCellular))
        XCTAssertFalse(VideoPreloadCenter.allowsMetadataOnlyPreload(environment: lowPowerCellular))
        XCTAssertFalse(VideoPreloadCenter.allowsMetadataOnlyPreload(environment: constrained))

        XCTAssertEqual(LocalHLSBridge.startupHedgeDelayNanoseconds(for: wifi), 190_000_000)
        XCTAssertEqual(LocalHLSBridge.startupHedgeDelayNanoseconds(for: normalCellular), 220_000_000)
        XCTAssertEqual(LocalHLSBridge.startupHedgeDelayNanoseconds(for: lowPowerCellular), 520_000_000)
        XCTAssertEqual(LocalHLSBridge.startupHedgeDelayNanoseconds(for: constrained), 620_000_000)

        XCTAssertEqual(normalCellular.startupForwardBufferDuration, 0.09, accuracy: 0.001)
        XCTAssertEqual(lowPowerCellular.startupForwardBufferDuration, 0.14, accuracy: 0.001)
        XCTAssertEqual(constrained.startupForwardBufferDuration, 0.14, accuracy: 0.001)

        XCTAssertTrue(
            VideoDetailViewModel.VideoNextPlaybackPreloadPolicy.shouldPreloadMetadataAfterFirstFrame(
                isInvalidated: false, usesStartupCaches: true, environment: wifi))
        XCTAssertTrue(
            VideoDetailViewModel.VideoNextPlaybackPreloadPolicy.shouldPreloadMetadataAfterFirstFrame(
                isInvalidated: false, usesStartupCaches: true, environment: normalCellular))
        XCTAssertFalse(
            VideoDetailViewModel.VideoNextPlaybackPreloadPolicy.shouldPreloadMetadataAfterFirstFrame(
                isInvalidated: false, usesStartupCaches: true, environment: lowPowerCellular))
        XCTAssertFalse(
            VideoDetailViewModel.VideoNextPlaybackPreloadPolicy.shouldPreloadMetadataAfterFirstFrame(
                isInvalidated: false, usesStartupCaches: true, environment: constrained))
    }

    @MainActor func testReleasePlaybackPriorityUnblocksUtilityPreloadAndDynamicPausePreservesVisibleSet() async throws {
        let center = VideoPreloadCenter()
        let sessionStore = SessionStore()
        let libraryStore = LibraryStore()
        let api = BiliAPIClient(
            sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore.shared)
        let videoA = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"aid":101,"bvid":"BV1FocusA","cid":10101,"title":"A"}"#.utf8))
        let videoB = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"aid":102,"bvid":"BV1FocusB","cid":10202,"title":"B"}"#.utf8))
        let cachedJSON = """
        {
          "quality": 80,
          "accept_quality": [80],
          "accept_description": ["1080P"],
          "dash": {
            "duration": 60,
            "video": [
              {"id": 80, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/v80.m4s", "bandwidth": 2000000, "codecs": "avc1.640028", "codecid": 7, "frameRate": "30"}
            ],
            "audio": [
              {"id": 30280, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/a.m4s", "bandwidth": 192000, "codecs": "mp4a.40.2"}
            ]
          }
        }
        """
        let cachedData = try JSONDecoder.bili.decode(PlayURLData.self, from: Data(cachedJSON.utf8))
        await center.store(
            cachedData, bvid: videoB.bvid, cid: 10202, page: nil, preferredQuality: 80,
            targetPreferredQuality: 80, cdnPreference: .automatic, warmsMedia: false)

        await center.prioritizePlayback(for: videoA)
        let blockedWhileFocused = await center.preloadPlayInfo(
            videoB, api: api, preferredQuality: 80, priority: .utility, warmsMedia: false)
        XCTAssertFalse(blockedWhileFocused)

        await center.releasePlaybackPriority(for: "BV1Other")
        let stillBlocked = await center.preloadPlayInfo(
            videoB, api: api, preferredQuality: 80, priority: .utility, warmsMedia: false)
        XCTAssertFalse(stillBlocked)

        await center.releasePlaybackPriority(for: videoA.bvid)
        let unblockedAfterRelease = await center.preloadPlayInfo(
            videoB, api: api, preferredQuality: 80, priority: .utility, warmsMedia: false)
        XCTAssertTrue(unblockedAfterRelease)

        let coordinator = DynamicFeedResourcePrefetchCoordinator(api: api, libraryStore: libraryStore)
        coordinator.recordVisibleVideoCard(bvid: "BV1VisKeep1")
        XCTAssertEqual(coordinator.visibleVideoCountForTesting, 1)
        coordinator.pauseVisibleDetailPrewarm()
        XCTAssertEqual(coordinator.visibleVideoCountForTesting, 1)
        coordinator.resetVisibleDetailPrewarm()
        XCTAssertEqual(coordinator.visibleVideoCountForTesting, 0)
    }

    func testPerformanceStoreEvictionPrefersNonReportablePreloadSessionsOverPlayedSessions() {
        let now = Date()
        var preloadOnlyNew = PlayerPerformanceSession(id: "BV1PreNew", title: "PreNew", lastUpdatedAt: now)
        preloadOnlyNew.startupSchedulerMessage = "piliPlusStylePlayURL result=success"
        var preloadOnlyOld = PlayerPerformanceSession(id: "BV1PreOld", title: "PreOld", lastUpdatedAt: now.addingTimeInterval(-2))
        preloadOnlyOld.manifestStageMessage = "routePrebuild=miss"
        var playedOldest = PlayerPerformanceSession(id: "BV1Played", title: "Played", lastUpdatedAt: now.addingTimeInterval(-10))
        playedOldest.firstFrameTotalMilliseconds = 163

        let mixed = [preloadOnlyNew, preloadOnlyOld, playedOldest]
        XCTAssertEqual(PlayerPerformanceStore.evictionIndex(in: mixed), 1)

        var playedNewer = PlayerPerformanceSession(id: "BV1Played2", title: "Played2", lastUpdatedAt: now)
        playedNewer.playURLMilliseconds = 25
        let allPlayed = [playedNewer, playedOldest]
        XCTAssertEqual(PlayerPerformanceStore.evictionIndex(in: allPlayed), 1)
    }

    @MainActor func testSynchronousPreloadMirrorPeekAndHomePauseGuard() async throws {
        let center = VideoPreloadCenter()
        let detail = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"aid":202,"bvid":"BV1Sync1120","cid":20202,"title":"Sync"}"#.utf8))
        XCTAssertNil(center.peekCachedDetail(for: "BV1Sync1120"))
        await center.storeDetail(detail)
        XCTAssertEqual(center.peekCachedDetail(for: "BV1Sync1120")?.cid, 20202)

        let playJSON = """
        {
          "quality": 112,
          "accept_quality": [112, 80],
          "accept_description": ["1080P+", "1080P"],
          "dash": {
            "duration": 90,
            "video": [
              {"id": 112, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/v112.m4s", "bandwidth": 3800000, "codecs": "avc1.640028", "codecid": 7, "frameRate": "30"}
            ],
            "audio": [
              {"id": 30280, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/a.m4s", "bandwidth": 192000, "codecs": "mp4a.40.2"}
            ]
          }
        }
        """
        let playData = try JSONDecoder.bili.decode(PlayURLData.self, from: Data(playJSON.utf8))
        XCTAssertNil(center.peekStartupPlayURL(for: "BV1Sync1120", cid: 20202, page: nil, preferredQuality: 116))
        await center.store(
            playData, bvid: "BV1Sync1120", cid: 20202, page: nil, preferredQuality: 116,
            targetPreferredQuality: 116, cdnPreference: .automatic, warmsMedia: false)
        let peeked = center.peekStartupPlayURL(for: "BV1Sync1120", cid: 20202, page: nil, preferredQuality: 116)
        XCTAssertEqual(peeked?.kind, .cache)
        XCTAssertEqual(peeked?.data.quality, 112)

        await center.invalidatePlayURLCache(for: "BV1Sync1120")
        XCTAssertNil(center.peekStartupPlayURL(for: "BV1Sync1120", cid: 20202, page: nil, preferredQuality: 116))

        let sessionStore = SessionStore()
        let libraryStore = LibraryStore()
        let api = BiliAPIClient(
            sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore.shared)
        let context = HomeFeedPreloadContext(api: api, preferredQuality: 80, cdnPreference: .automatic)
        let homePreload = HomeFeedPreloadActions()
        XCTAssertFalse(homePreload.isPausedForTesting)
        homePreload.pauseVisiblePreload()
        XCTAssertTrue(homePreload.isPausedForTesting)
        homePreload.recordCardDisappearance(detail)
        XCTAssertTrue(homePreload.isPausedForTesting)
        homePreload.resumeVisiblePreloadIfNeeded(context: context)
        XCTAssertFalse(homePreload.isPausedForTesting)
        homePreload.pauseVisiblePreload()
    }

    @MainActor func testCrossBuildPerformanceSessionIsolationAndVerifiedCeilingPreloadHit() async throws {
        XCTAssertFalse(
            PlayerPerformanceStore.shouldAcceptPersistedSessions(
                persistedBuildVersion: nil, currentBuildVersion: "1121"))
        XCTAssertFalse(
            PlayerPerformanceStore.shouldAcceptPersistedSessions(
                persistedBuildVersion: "1120", currentBuildVersion: "1121"))
        XCTAssertTrue(
            PlayerPerformanceStore.shouldAcceptPersistedSessions(
                persistedBuildVersion: "1121", currentBuildVersion: "1121"))
        XCTAssertTrue(
            PlayerPerformanceStore.shouldAcceptPersistedSessions(
                persistedBuildVersion: nil, currentBuildVersion: nil))

        let center = VideoPreloadCenter()
        let cappedJSON = """
        {
          "quality": 80,
          "accept_quality": [116, 112, 80, 64],
          "accept_description": ["1080P60", "1080P+", "1080P", "720P"],
          "dash": {
            "duration": 120,
            "video": [
              {"id": 80, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/v80-av1.m4s", "bandwidth": 1600000, "codecs": "av01.0.08M.08.0.110.01.01.01.0", "codecid": 13, "frameRate": "30"},
              {"id": 80, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/v80-avc.m4s", "bandwidth": 1800000, "codecs": "avc1.640028", "codecid": 7, "frameRate": "30"}
            ],
            "audio": [
              {"id": 30280, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/a.m4s", "bandwidth": 192000, "codecs": "mp4a.40.2"}
            ]
          }
        }
        """
        let rawData = try JSONDecoder.bili.decode(PlayURLData.self, from: Data(cappedJSON.utf8))
        XCTAssertTrue(rawData.shouldRefetchForPreferredQuality(116))
        let verifiedData = rawData.withVerifiedUnavailableAboveQuality(80)
        XCTAssertFalse(verifiedData.shouldRefetchForPreferredQuality(116))

        await center.store(
            verifiedData, bvid: "BV1GX851121", cid: 30303, page: nil, preferredQuality: 116,
            targetPreferredQuality: 116, cdnPreference: .automatic, warmsMedia: false)
        let peeked = center.peekStartupPlayURL(for: "BV1GX851121", cid: 30303, page: nil, preferredQuality: 116)
        XCTAssertEqual(peeked?.kind, .cache)
        XCTAssertEqual(peeked?.data.highestPlayableQuality, 80)
        let missesPreferred = await center.cachedPlayURLMissingPreferredQuality(
            for: "BV1GX851121", cid: 30303, page: nil, preferredQuality: 116)
        XCTAssertFalse(missesPreferred)
        XCTAssertTrue(
            VideoDetailViewModel.canAcceptCachedPlayURLForStartup(
                data: verifiedData, variants: verifiedData.playVariants, requestedQuality: 116,
                requiresExactRequestedQuality: false))
    }

    @MainActor func testSynchronousStandbyPrewarmOnPressHitsSameTickConsume() async throws {
        let bvid = "BV1SyncStb12"
        let cid = 40404
        let video = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"aid":404,"bvid":"\#(bvid)","cid":\#(cid),"title":"SyncStandby"}"#.utf8))
        let playJSON = """
        {
          "quality": 112,
          "accept_quality": [112, 80],
          "accept_description": ["1080P+", "1080P"],
          "dash": {
            "duration": 90,
            "video": [
              {"id": 112, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/v112.m4s", "bandwidth": 3600000, "codecs": "avc1.640028", "codecid": 7, "frameRate": "30"}
            ],
            "audio": [
              {"id": 30280, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/a.m4s", "bandwidth": 192000, "codecs": "mp4a.40.2"}
            ]
          }
        }
        """
        let playData = try JSONDecoder.bili.decode(PlayURLData.self, from: Data(playJSON.utf8))
        await VideoPreloadCenter.shared.store(
            playData, bvid: bvid, cid: cid, page: nil, preferredQuality: 112,
            targetPreferredQuality: 112, cdnPreference: .automatic, warmsMedia: false)
        defer { Task { await VideoPreloadCenter.shared.invalidatePlayURLCache(for: bvid) } }

        let pool = VideoPlaybackStandbyPool(entryTTL: 15)
        defer { pool.clear(reason: "testTeardown") }
        pool.prewarmOnPress(
            video: video, preferredQuality: 112, cdnPreference: .automatic,
            codecPreference: .fallbackWithoutAV1, requiresHardwareDecode: false,
            prefersBackupAudioURL: false, cookieHeader: nil, autoplayEnabled: true,
            allowsPrewarmInTests: true)
        // Must already be installed synchronously in the exact same RunLoop tick (zero await)!
        XCTAssertTrue(pool.hasReusableEntry(bvid: bvid, cid: cid))
        let variant = try XCTUnwrap(
            VideoPlaybackStandbyPool.selectDefaultVariant(
                from: playData, preferredQuality: 112, cdnPreference: .automatic,
                codecPreference: .fallbackWithoutAV1, requiresHardwareDecode: false,
                prefersBackupAudioURL: false))
        let consumed = pool.consume(bvid: bvid, cid: cid, variant: variant, cdnPreference: .automatic)
        XCTAssertNotNil(consumed)
        consumed?.stop(reason: .replacedByAnotherPlayer)
    }

    @MainActor func testPortraitFeedLaunchPreheaterBindsPortraitFeedBeforeFirstRender() throws {
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(#"{"aid":505,"bvid":"BV1Portrait1123","cid":50505,"title":"PortraitPreheat"}"#.utf8))
        let sessionStore = SessionStore()
        let libraryStore = LibraryStore()
        let api = BiliAPIClient(
            sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore.shared)
        let sponsorBlock = SponsorBlockService()
        let portraitSession = PortraitFeedSession(
            startVideo: video, candidates: [video], source: nil, allowsVerticalPaging: false)
        let preheater = VideoDetailLaunchPreheater(entryTTL: 15)
        defer { preheater.clear(reason: "testTeardown") }

        let preheated = preheater.preheat(
            seedVideo: video, api: api, libraryStore: libraryStore, sessionStore: sessionStore,
            sponsorBlockService: sponsorBlock, portraitFeed: portraitSession, startsLoad: false)
        XCTAssertTrue(preheated.portraitFeed === portraitSession)
        XCTAssertTrue(preheated.portraitFeedTopToolbarModel.isPortraitFeedActive)

        let claimed = try XCTUnwrap(preheater.claim(for: video))
        let holder = VideoDetailViewModelHolder(preheatedViewModel: claimed)
        holder.configure(
            seedVideo: video, api: api, libraryStore: libraryStore, sessionStore: sessionStore,
            sponsorBlockService: sponsorBlock, portraitFeed: portraitSession)
        XCTAssertTrue(holder.viewModel === claimed)
        XCTAssertTrue(holder.viewModel?.portraitFeed === portraitSession)
        claimed.stopPlaybackForNavigation()
    }

    @MainActor func testSynchronousHLSBridgePrepareInstallsPlayerItemInZeroAwaitsWhenRoutePlanAndListenerWarm() async throws {
        let fixture = try await DeterministicDASHPlaybackFixture.make()
        defer { fixture.server.stop() }
        let source = fixture.primarySource
        await LocalHLSBridge.clearWarmupCache(for: fixture.mediaURLStrings)

        let engine = AVPlayerHLSBridgeEngine()
        defer { engine.stop() }

        // Cold cache: synchronous fast-path cleanly falls back without partial state.
        XCTAssertFalse(engine.prepareSynchronouslyIfPossible(source: source))
        XCTAssertNil(engine.debugCurrentPlayerItem)

        // Warm RoutePlan + shared loopback proxy listener (mirrors .routePlanOnly feed prewarm).
        let videoURL = try XCTUnwrap(source.videoURL)
        let audioURL = try XCTUnwrap(source.audioURL)
        let videoTrack = HLSBridgeTrack(
            url: videoURL, fallbackURLs: [], stream: source.videoStream, mediaType: .video,
            dynamicRange: source.dynamicRange)
        let audioTrack = HLSBridgeTrack(
            url: audioURL, fallbackURLs: [], stream: source.audioStream, mediaType: .audio)
        let prebuilt = await LocalHLSBridge.prebuildRoutePlan(
            videoTrack: videoTrack, audioTrack: audioTrack, durationHint: source.durationHint,
            headers: source.httpHeaders, metricsID: source.metricsID)
        XCTAssertTrue(prebuilt)
        _ = try await LocalHLSBridge.ensureSharedProxyListeningPort()

        // Must install AVPlayerItem and LocalHLSBridge in the exact same synchronous call (zero await)!
        XCTAssertTrue(engine.prepareSynchronouslyIfPossible(source: source))
        XCTAssertNotNil(engine.debugCurrentPlayerItem)
        XCTAssertTrue(engine.debugHasLocalBridgeSession)
        await LocalHLSBridge.clearWarmupCache(for: fixture.mediaURLStrings)
    }

    @MainActor func testStandbyPoolConsumeStopsAndClearsStaleCrossVideoEntryOnMismatch() throws {
        let playJSONA = """
        {
          "quality": 112,
          "accept_quality": [112],
          "accept_description": ["1080P+"],
          "dash": {
            "duration": 60,
            "video": [
              {"id": 112, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/va.m4s", "bandwidth": 3200000, "codecs": "avc1.640028", "codecid": 7, "frameRate": "30"}
            ],
            "audio": [
              {"id": 30280, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/aa.m4s", "bandwidth": 192000, "codecs": "mp4a.40.2"}
            ]
          }
        }
        """
        let playJSONB = """
        {
          "quality": 112,
          "accept_quality": [112],
          "accept_description": ["1080P+"],
          "dash": {
            "duration": 60,
            "video": [
              {"id": 112, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/vb.m4s", "bandwidth": 3200000, "codecs": "avc1.640028", "codecid": 7, "frameRate": "30"}
            ],
            "audio": [
              {"id": 30280, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/ab.m4s", "bandwidth": 192000, "codecs": "mp4a.40.2"}
            ]
          }
        }
        """
        let dataA = try JSONDecoder.bili.decode(PlayURLData.self, from: Data(playJSONA.utf8))
        let dataB = try JSONDecoder.bili.decode(PlayURLData.self, from: Data(playJSONB.utf8))
        let variantA = try XCTUnwrap(dataA.playVariants.first)
        let variantB = try XCTUnwrap(dataB.playVariants.first)

        let stalePlayerA = PlayerStateViewModel(
            videoURL: variantA.videoURL, audioURL: variantA.audioURL,
            videoStream: variantA.videoStream, audioStream: variantA.audioStream,
            alternateVideoRenditions: [], title: "VideoA", authorName: nil,
            referer: "https://www.bilibili.com/video/BV1StaleA", durationHint: 60, resumeTime: 0,
            startupResumePolicy: .deferred, dynamicRange: variantA.dynamicRange,
            cdnPreference: .automatic, metricsID: "BV1StaleA", httpHeaders: [:],
            artworkURL: nil, playbackContentMode: .video)

        let pool = VideoPlaybackStandbyPool(entryTTL: 20)
        pool.storeForTesting(
            bvid: "BV1StaleA", cid: 1001, variant: variantA, cdnPreference: .automatic,
            playerViewModel: stalePlayerA)
        XCTAssertTrue(pool.hasActiveEntry)
        XCTAssertFalse(stalePlayerA.isTerminated)

        let consumed = pool.consume(bvid: "BV1TargetB", cid: 2002, variant: variantB, cdnPreference: .automatic)
        XCTAssertNil(consumed)
        XCTAssertFalse(pool.hasActiveEntry)
        XCTAssertTrue(stalePlayerA.isTerminated)
    }

    func testHLSCachePendingJoinTimeoutAdaptsToCellularAndConstrainedNetworks() {
        let wifi = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
        let unknown = PlaybackEnvironment(
            networkClass: .unknown, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
        let cellular = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
        let constrained = PlaybackEnvironment(
            networkClass: .constrained, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)

        XCTAssertEqual(HLSCachePendingWaiter.pendingJoinTimeoutNanoseconds(for: wifi), 260_000_000)
        XCTAssertEqual(HLSCachePendingWaiter.pendingJoinTimeoutNanoseconds(for: unknown), 420_000_000)
        XCTAssertEqual(HLSCachePendingWaiter.pendingJoinTimeoutNanoseconds(for: cellular), 700_000_000)
        XCTAssertEqual(HLSCachePendingWaiter.pendingJoinTimeoutNanoseconds(for: constrained), 900_000_000)
    }

    @MainActor func testStandbyPoolAbandonedPressCleanupReclaimsScrollTouchWithoutAffectingNextTrigger() async throws {
        let playJSON = """
        {
          "quality": 112,
          "accept_quality": [112],
          "accept_description": ["1080P+"],
          "dash": {
            "duration": 60,
            "video": [
              {"id": 112, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/vscroll.m4s", "bandwidth": 3200000, "codecs": "avc1.640028", "codecid": 7, "frameRate": "30"}
            ],
            "audio": [
              {"id": 30280, "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/ascroll.m4s", "bandwidth": 192000, "codecs": "mp4a.40.2"}
            ]
          }
        }
        """
        let data = try JSONDecoder.bili.decode(PlayURLData.self, from: Data(playJSON.utf8))
        let variant = try XCTUnwrap(data.playVariants.first)
        let scrollPlayer = PlayerStateViewModel(
            videoURL: variant.videoURL, audioURL: variant.audioURL,
            videoStream: variant.videoStream, audioStream: variant.audioStream,
            alternateVideoRenditions: [], title: "ScrollTouch", authorName: nil,
            referer: "https://www.bilibili.com/video/BV1ScrollA", durationHint: 60, resumeTime: 0,
            startupResumePolicy: .deferred, dynamicRange: variant.dynamicRange,
            cdnPreference: .automatic, metricsID: "BV1ScrollA", httpHeaders: [:],
            artworkURL: nil, playbackContentMode: .video)

        let pool = VideoPlaybackStandbyPool(entryTTL: 20)
        pool.storeForTesting(
            bvid: "BV1ScrollA", cid: 1001, variant: variant, cdnPreference: .automatic,
            playerViewModel: scrollPlayer, trigger: .userPress)
        pool.scheduleAbandonedPressCleanup(forBVID: "BV1ScrollA", graceNanoseconds: 25_000_000)
        try await Task.sleep(nanoseconds: 90_000_000)
        XCTAssertFalse(pool.hasActiveEntry)
        XCTAssertTrue(scrollPlayer.isTerminated)

        // Related route-plan policy allows top 2 on Wi-Fi & normal cellular, blocks constrained/low-power.
        let wifi = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
        let cell = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
        let constrained = PlaybackEnvironment(
            networkClass: .constrained, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
        let lowPowerCell = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: true, isThermallyConstrained: false, thermalPressure: .nominal)
        XCTAssertTrue(VideoDetailViewModel.VideoNextPlaybackPreloadPolicy.shouldWarmRelatedRoutePlan(at: 0, environment: wifi))
        XCTAssertTrue(VideoDetailViewModel.VideoNextPlaybackPreloadPolicy.shouldWarmRelatedRoutePlan(at: 1, environment: cell))
        XCTAssertFalse(VideoDetailViewModel.VideoNextPlaybackPreloadPolicy.shouldWarmRelatedRoutePlan(at: 2, environment: cell))
        XCTAssertFalse(VideoDetailViewModel.VideoNextPlaybackPreloadPolicy.shouldWarmRelatedRoutePlan(at: 0, environment: constrained))
        XCTAssertFalse(VideoDetailViewModel.VideoNextPlaybackPreloadPolicy.shouldWarmRelatedRoutePlan(at: 0, environment: lowPowerCell))
    }

    @MainActor func testStandbyIdentityAndSyncRoutePlanSurviveCDNHostReordering() async throws {
        // 1. Standby identity for the same DASH stream must stay identical even when selected CDN URL
        // flips between upos (/upgcxcode/...) and mcdn/external (/v1/resource/... or edge.mountaintoys.cn).
        let streamJSON = """
        {
          "id": 112,
          "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/90/44/1528494490/1528494490-1-30112.m4s",
          "backupUrl": ["https://xy1x2x3x4xy.mcdn.bilivideo.cn:4483/v1/resource/1528494490-1-30112.m4s"],
          "bandwidth": 3600000,
          "codecs": "av01.0.08M.08.0.110.01.01.01.0",
          "codecid": 13,
          "frameRate": "30",
          "SegmentBase": { "Initialization": "0-999", "indexRange": "1000-2499" }
        }
        """
        let audioJSON = """
        {
          "id": 30280,
          "baseUrl": "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/90/44/1528494490/1528494490-1-30280.m4s",
          "backupUrl": ["https://1.2.3.4.edge.mountaintoys.cn/v1/resource/1528494490-1-30280.m4s"],
          "bandwidth": 192000,
          "codecs": "mp4a.40.2",
          "SegmentBase": { "Initialization": "0-799", "indexRange": "800-1899" }
        }
        """
        let videoStream = try JSONDecoder.bili.decode(DASHStream.self, from: Data(streamJSON.utf8))
        let audioStream = try JSONDecoder.bili.decode(DASHStream.self, from: Data(audioJSON.utf8))
        let variantHostA = PlayVariant(
            quality: 112, title: "1080P+",
            videoURL: URL(string: videoStream.baseURL),
            audioURL: URL(string: audioStream.baseURL),
            videoStream: videoStream, audioStream: audioStream,
            codec: "AV1", resolution: "1920x1080", frameRate: "30", bandwidth: 3600000, isHDR: false, badge: nil)
        let variantHostB = PlayVariant(
            quality: 112, title: "1080P+",
            videoURL: URL(string: "https://xy1x2x3x4xy.mcdn.bilivideo.cn:4483/v1/resource/1528494490-1-30112.m4s"),
            audioURL: URL(string: "https://1.2.3.4.edge.mountaintoys.cn/v1/resource/1528494490-1-30280.m4s"),
            videoStream: videoStream, audioStream: audioStream,
            codec: "AV1", resolution: "1920x1080", frameRate: "30", bandwidth: 3600000, isHDR: false, badge: nil)
        XCTAssertEqual(
            VideoPlaybackStandbyPool.standbyIdentity(bvid: "BV1Reorder1126", cid: 1528494490, variant: variantHostA, cdnPreference: .automatic),
            VideoPlaybackStandbyPool.standbyIdentity(bvid: "BV1Reorder1126", cid: 1528494490, variant: variantHostB, cdnPreference: .automatic))

        // 2. Synchronous RoutePlan peek must still hit when fallback/primary URL order flips between prebuild and tap.
        let fixture = try await DeterministicDASHPlaybackFixture.make()
        defer { fixture.server.stop() }
        let source = fixture.primarySource
        let videoURL = try XCTUnwrap(source.videoURL)
        let audioURL = try XCTUnwrap(source.audioURL)
        let altVideoURL = URL(string: "\(videoURL.absoluteString)?mirror=alt")!
        let altAudioURL = URL(string: "\(audioURL.absoluteString)?mirror=alt")!
        await LocalHLSBridge.clearWarmupCache(
            for: fixture.mediaURLStrings.union([altVideoURL.absoluteString, altAudioURL.absoluteString]))

        let prebuildVideo = HLSBridgeTrack(
            url: videoURL, fallbackURLs: [altVideoURL], stream: source.videoStream, mediaType: .video,
            dynamicRange: source.dynamicRange)
        let prebuildAudio = HLSBridgeTrack(
            url: audioURL, fallbackURLs: [altAudioURL], stream: source.audioStream, mediaType: .audio)
        let prebuilt = await LocalHLSBridge.prebuildRoutePlan(
            videoTrack: prebuildVideo, audioTrack: prebuildAudio, durationHint: source.durationHint,
            headers: source.httpHeaders, metricsID: source.metricsID)
        XCTAssertTrue(prebuilt)
        _ = try await LocalHLSBridge.ensureSharedProxyListeningPort()

        // Reordered primary/fallback URLs on tap must still hit the cached RoutePlan synchronously!
        let reorderedVideo = HLSBridgeTrack(
            url: altVideoURL, fallbackURLs: [videoURL], stream: source.videoStream, mediaType: .video,
            dynamicRange: source.dynamicRange)
        let reorderedAudio = HLSBridgeTrack(
            url: altAudioURL, fallbackURLs: [audioURL], stream: source.audioStream, mediaType: .audio)
        let syncBridge = LocalHLSBridge.makeSynchronouslyIfCached(
            videoTracks: [reorderedVideo], audioTrack: reorderedAudio, headers: source.httpHeaders,
            metricsID: source.metricsID)
        XCTAssertNotNil(syncBridge)
        syncBridge?.stop()
        await LocalHLSBridge.clearWarmupCache(
            for: fixture.mediaURLStrings.union([altVideoURL.absoluteString, altAudioURL.absoluteString]))
    }
}
