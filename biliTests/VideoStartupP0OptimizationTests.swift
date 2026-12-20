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
        XCTAssertTrue(HomeFeedPreloadActions.shouldWarmRoutePlanForStableVisibleCard(preloadedCountBeforeInsert: 0, environment: wifiEnv))
        XCTAssertTrue(HomeFeedPreloadActions.shouldWarmRoutePlanForStableVisibleCard(preloadedCountBeforeInsert: 1, environment: wifiEnv))
        XCTAssertFalse(HomeFeedPreloadActions.shouldWarmRoutePlanForStableVisibleCard(preloadedCountBeforeInsert: 2, environment: wifiEnv))
        XCTAssertFalse(HomeFeedPreloadActions.shouldWarmRoutePlanForStableVisibleCard(preloadedCountBeforeInsert: 0, environment: cellEnv))
        XCTAssertEqual(HomeFeedPreloadActions.stableVisiblePreloadLimit(for: wifiEnv), 5)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisiblePreloadLimit(for: cellEnv), 2)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisiblePreloadLimit(for: constrainedEnv), 0)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisiblePreloadLimit(for: lowPowerCellEnv), 0)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisiblePreloadDelayNanoseconds(for: wifiEnv), 350_000_000)
        XCTAssertEqual(HomeFeedPreloadActions.stableVisiblePreloadDelayNanoseconds(for: cellEnv), 450_000_000)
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

    func testHomeFeedPaginationSentinelTriggersWindowAndLastCell() throws {
        let cells = try (1...20).map { index -> HomeVideoCellModel in
            let video = try JSONDecoder.bili.decode(
                VideoItem.self, from: Data(#"{"aid":\#(index),"bvid":"BV1Home\#(index)","cid":\#(index),"title":"V\#(index)"}"#.utf8))
            return HomeVideoCellModel(video: video, index: index - 1)
        }
        let ids = HomeFeedPaginationSentinel.triggerIDs(in: cells, window: 6)
        XCTAssertEqual(ids, Set(["BV1Home15", "BV1Home20"]))
        XCTAssertEqual(HomeFeedPaginationSentinel.triggerIDs(in: Array(cells.prefix(1)), window: 6), Set(["BV1Home1"]))
        XCTAssertTrue(HomeFeedPaginationSentinel.triggerIDs(in: [], window: 6).isEmpty)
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

    func testSearchPaginationSentinelTriggersWindowAndLastResult() throws {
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

        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.maxPrewarmedCount(for: wifiEnv), 18)
        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.maxPrewarmedCount(for: cellEnv), 10)
        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.maxPrewarmedCount(for: constrainedEnv), 0)
        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.maxPrewarmedCount(for: lowPowerCellEnv), 0)
        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.debounceNanoseconds(for: wifiEnv), 250_000_000)
        XCTAssertEqual(DynamicVisibleDetailPrewarmPolicy.debounceNanoseconds(for: cellEnv), 350_000_000)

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
                bvid: "BV1dynCellOk", alreadyRequested: [], prewarmedCount: 9, environment: cellEnv))
        XCTAssertFalse(
            DynamicVisibleDetailPrewarmPolicy.shouldAllowPrewarm(
                bvid: "BV1dynCellCap", alreadyRequested: [], prewarmedCount: 10, environment: cellEnv))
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
}
