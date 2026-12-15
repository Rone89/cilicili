import Foundation
import XCTest

@testable import bili

final class DailyPicksTests: XCTestCase {
    private static let fixedNow = Date(timeIntervalSince1970: 1_765_800_000) // 2025-12-15

    func testRegionResolutionMapsLeafTIDsAndFallbackNames() {
        XCTAssertEqual(DailyPicksRegion.resolve(tid: 188, tname: nil).title, "科技")
        XCTAssertEqual(DailyPicksRegion.resolve(tid: 95, tname: "数码").id, 188)
        XCTAssertEqual(DailyPicksRegion.resolve(tid: 201, tname: "科学科普").id, 36)
        XCTAssertEqual(DailyPicksRegion.resolve(tid: 17, tname: "单机游戏").id, 4)
        XCTAssertEqual(DailyPicksRegion.resolve(tid: nil, tname: "美食测评").id, 211)
        XCTAssertEqual(DailyPicksRegion.resolve(tid: 999_999, tname: "未知标签").id, 0)
    }

    func testProfileBuilderWeightsRecencyCompletionFavoritesAndFollowings() {
        let now = Self.fixedNow
        let signals: [DailyPicksSignalEntry] = [
            // Recent high-completion tech video
            DailyPicksSignalEntry(
                bvid: "BV1tech01", aid: 1, title: "Swift 并发实战与 iOS 性能优化",
                ownerMID: 1001, ownerName: "科技UP", tid: 95, tname: "数码", duration: 600,
                timestamp: now.addingTimeInterval(-2 * 86_400), completionRatio: 0.92, kind: .history),
            DailyPicksSignalEntry(
                bvid: "BV1tech02", aid: 2, title: "M5 芯片深度拆解测试",
                ownerMID: 1001, ownerName: "科技UP", tid: 188, tname: "科技", duration: 720,
                timestamp: now.addingTimeInterval(-3 * 86_400), completionRatio: 0.85, kind: .history),
            // Older low-completion bounce in entertainment
            DailyPicksSignalEntry(
                bvid: "BV1ent01", aid: 3, title: "随手点开的短视频",
                ownerMID: 2002, ownerName: "娱乐UP", tid: 71, tname: "综艺", duration: 120,
                timestamp: now.addingTimeInterval(-45 * 86_400), completionRatio: 0.08, kind: .history),
            // Favorite in knowledge
            DailyPicksSignalEntry(
                bvid: "BV1know01", aid: 4, title: "宏观经济学入门全解析",
                ownerMID: 3003, ownerName: "知识UP", tid: 36, tname: "知识", duration: 900,
                timestamp: now.addingTimeInterval(-10 * 86_400), completionRatio: nil, kind: .favorite),
            // Following
            DailyPicksSignalEntry(
                bvid: nil, aid: nil, title: "科技UP",
                ownerMID: 1001, ownerName: "科技UP", tid: nil, tname: nil, duration: nil,
                timestamp: now, completionRatio: nil, kind: .following),
        ]

        let profile = DailyPicksProfileBuilder.build(
            from: signals, extraWatchedBVIDs: ["BV1localWatched"], now: now)

        XCTAssertEqual(profile.summary.historySampleCount, 3)
        XCTAssertEqual(profile.summary.favoriteCount, 1)
        XCTAssertEqual(profile.summary.followingCount, 1)
        XCTAssertTrue(profile.watchedBVIDs.contains("BV1tech01"))
        XCTAssertTrue(profile.watchedBVIDs.contains("BV1localWatched"))
        XCTAssertTrue(profile.followedOwnerMIDs.contains(1001))
        XCTAssertEqual(profile.summary.topRegionTitles.first, "科技")
        XCTAssertGreaterThan(profile.regionWeights[188] ?? 0, profile.regionWeights[5] ?? 0)
        XCTAssertEqual(profile.preferredDurationSeconds, 720)
        XCTAssertEqual(profile.topRankingRegionIDs(limit: 3).first, 188)
    }

    func testScoringEngineExcludesWatchedBlockedAndChargingAndEnforcesDiversity() {
        let now = Self.fixedNow
        let profile = DailyPicksProfileBuilder.build(
            from: [
                DailyPicksSignalEntry(
                    bvid: "BV1watched", aid: 1, title: "已看视频",
                    ownerMID: 10, ownerName: "科技UP", tid: 188, tname: "科技", duration: 600,
                    timestamp: now.addingTimeInterval(-86_400), completionRatio: 0.9, kind: .history),
                DailyPicksSignalEntry(
                    bvid: nil, aid: nil, title: "科技UP",
                    ownerMID: 10, ownerName: "科技UP", tid: nil, tname: nil, duration: nil,
                    timestamp: now, completionRatio: nil, kind: .following),
            ],
            now: now)

        var candidates: [DailyPicksCandidate] = [
            // Should be excluded: watched
            Self.makeCandidate(bvid: "BV1watched", tid: 188, ownerMID: 10, views: 500_000, fav: 30_000, sources: [.popular]),
            // Should be excluded: blocked owner
            Self.makeCandidate(bvid: "BV1blocked", tid: 188, ownerMID: 999, views: 800_000, fav: 40_000, sources: [.popular]),
            // Should be excluded: charging exclusive
            Self.makeCandidate(
                bvid: "BV1charging", tid: 188, ownerMID: 11, views: 800_000, fav: 40_000, sources: [.popular],
                isChargingExclusive: true),
            // Same followed owner (10) twice — only 1 should enter Today Picks
            Self.makeCandidate(
                bvid: "BV1techA", tid: 188, ownerMID: 10, views: 300_000, fav: 18_000, sources: [.ranking(regionID: 188)],
                rank: 1),
            Self.makeCandidate(
                bvid: "BV1techB", tid: 188, ownerMID: 10, views: 280_000, fav: 16_000, sources: [.popular]),
        ]
        // Add plenty of distinct-owner candidates across 科技 (188), 知识 (36), 游戏 (4)
        for index in 1...8 {
            candidates.append(
                Self.makeCandidate(
                    bvid: "BV1tech_\(index)", tid: 188, ownerMID: 100 + index, views: 200_000 + index * 5000,
                    fav: 9_000, sources: [.ranking(regionID: 188)], rank: index + 2))
            candidates.append(
                Self.makeCandidate(
                    bvid: "BV1know_\(index)", tid: 36, ownerMID: 200 + index, views: 180_000 + index * 4000,
                    fav: 8_000, sources: index == 1 ? [.weekly] : [.ranking(regionID: 36)], rank: index))
            candidates.append(
                Self.makeCandidate(
                    bvid: "BV1game_\(index)", tid: 4, ownerMID: 300 + index, views: 150_000 + index * 3000,
                    fav: 5_000, sources: [.popular]))
        }

        let snapshot = DailyPicksScoringEngine.generateSnapshot(
            dayKey: "2025-12-15",
            accountMID: 42,
            isSignedIn: true,
            candidates: candidates,
            profile: profile,
            blockedOwnerMIDs: [999],
            excludedBVIDs: [],
            previousBatchIndex: 0,
            degradedSources: [],
            configuration: DailyPicksScoringConfiguration(todayPickCount: 6, maxRegionSections: 5, itemsPerRegion: 3),
            now: now)

        let allIDs = Set(snapshot.allDisplayedVideos.map(\.video.bvid))
        XCTAssertFalse(allIDs.contains("BV1watched"))
        XCTAssertFalse(allIDs.contains("BV1blocked"))
        XCTAssertFalse(allIDs.contains("BV1charging"))
        XCTAssertEqual(snapshot.todayPicks.count, 6)

        // Per-owner cap (1) and per-region cap (2) in Today Picks
        let owner10InToday = snapshot.todayPicks.filter { $0.video.ownerMID == 10 }
        XCTAssertEqual(owner10InToday.count, 1)
        XCTAssertEqual(owner10InToday.first?.reasonText, "关注的 UP")

        let regionCountsInToday = Dictionary(grouping: snapshot.todayPicks, by: \.primaryRegionID).mapValues(\.count)
        XCTAssertTrue(regionCountsInToday.values.allSatisfy { $0 <= 2 })

        // Region sections exclude Today Picks, place highest-affinity region (科技 188) first, and honor itemsPerRegion = 3
        let todaySet = Set(snapshot.todayPicks.map(\.video.bvid))
        XCTAssertEqual(snapshot.regionSections.first?.regionID, 188)
        for section in snapshot.regionSections {
            XCTAssertEqual(section.items.count, 3)
            XCTAssertTrue(section.items.allSatisfy { !todaySet.contains($0.video.bvid) })
        }
        XCTAssertTrue(snapshot.hasRemainingCandidates)
    }

    func testDiskStorePersistsAndIsolatesByDayKeyAndAccount() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DailyPicksDiskStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = DailyPicksDiskStore(directoryURL: tempDir)
        let snapshot = DailyPicksSnapshot(
            dayKey: "2025-12-15", generatedAt: Self.fixedNow, batchIndex: 1, isSignedIn: true, accountMID: 77,
            profileSummary: DailyPicksProfileSummary(
                historySampleCount: 10, favoriteCount: 2, watchLaterCount: 1, followingCount: 5,
                topRegionTitles: ["科技"], preferredDurationSeconds: 500),
            todayPicks: [
                DailyPicksScoredVideo(
                    video: Self.makeCandidate(bvid: "BV1store01", tid: 188, ownerMID: 1, views: 1000, fav: 50, sources: [.popular]).video,
                    primaryRegionID: 188, primaryRegionTitle: "科技", score: 88.5, reasonText: "常看科技", sourceLabels: ["热门"]),
            ],
            regionSections: [], degradedSources: [], shownBVIDsToday: ["BV1store01"], hasRemainingCandidates: true)

        store.save(snapshot: snapshot, poolCache: nil)

        XCTAssertEqual(store.loadSnapshot(forDayKey: "2025-12-15", accountMID: 77, isSignedIn: true), snapshot)
        XCTAssertNil(store.loadSnapshot(forDayKey: "2025-12-16", accountMID: 77, isSignedIn: true))
        XCTAssertNil(store.loadSnapshot(forDayKey: "2025-12-15", accountMID: 88, isSignedIn: true))
        XCTAssertNil(store.loadSnapshot(forDayKey: "2025-12-15", accountMID: 77, isSignedIn: false))

        store.clearAll()
        XCTAssertNil(store.loadSnapshot(forDayKey: "2025-12-15", accountMID: 77, isSignedIn: true))
    }

    @MainActor func testViewModelLoadsCachesRotatesWithoutRepeatsAndHandlesDegradedSources() async {
        let suiteName = "cc.bili.tests.dailyPicks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DailyPicksVMTests-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore(service: "cc.bili.tests.dp.\(UUID().uuidString)", defaults: defaults))
        let diskStore = DailyPicksDiskStore(directoryURL: tempDir)
        let mockAPI = MockDailyPicksAPIClient(failWeekly: true)

        let vm1 = DailyPicksViewModel(
            api: mockAPI, libraryStore: libraryStore, sessionStore: sessionStore, diskStore: diskStore,
            nowProvider: { Self.fixedNow })

        // 1. Initial load fetches once, succeeds despite weekly failing, and populates Today + Region sections.
        await vm1.loadIfNeeded()
        let firstSnapshot = try? XCTUnwrap(vm1.snapshot)
        XCTAssertNotNil(firstSnapshot)
        XCTAssertEqual(firstSnapshot?.batchIndex, 1)
        XCTAssertEqual(firstSnapshot?.todayPicks.count, 6)
        XCTAssertFalse(firstSnapshot?.regionSections.isEmpty ?? true)
        XCTAssertTrue(firstSnapshot?.degradedSources.contains("每周必看") == true)
        let networkCallsAfterInitial = await mockAPI.popularFetchCount
        XCTAssertEqual(networkCallsAfterInitial, 1)

        // 2. A fresh ViewModel on the same day restores from disk with ZERO additional network calls.
        let vm2 = DailyPicksViewModel(
            api: mockAPI, libraryStore: libraryStore, sessionStore: sessionStore, diskStore: diskStore,
            nowProvider: { Self.fixedNow })
        await vm2.loadIfNeeded()
        XCTAssertEqual(vm2.snapshot, firstSnapshot)
        let networkCallsAfterRestore = await mockAPI.popularFetchCount
        XCTAssertEqual(networkCallsAfterRestore, 1)

        // 3. Rotating batch produces Batch 2 from cached daily pool with ZERO overlap and ZERO extra network calls.
        let batch1IDs = Set(firstSnapshot?.allDisplayedVideos.map(\.video.bvid) ?? [])
        await vm2.rotateBatch()
        let secondSnapshot = vm2.snapshot
        XCTAssertEqual(secondSnapshot?.batchIndex, 2)
        let batch2IDs = Set(secondSnapshot?.allDisplayedVideos.map(\.video.bvid) ?? [])
        XCTAssertFalse(batch2IDs.isEmpty)
        XCTAssertTrue(batch1IDs.isDisjoint(with: batch2IDs))
        let networkCallsAfterRotate = await mockAPI.popularFetchCount
        XCTAssertEqual(networkCallsAfterRotate, 1)

        // 4. Updating itemsPerRegion persists & clamps (2...5) and recomputes in-place without advancing batchIndex.
        vm2.updateItemsPerRegion(4)
        XCTAssertEqual(libraryStore.dailyPicksPerRegionCount, 4)
        XCTAssertEqual(vm2.snapshot?.batchIndex, 2)
        vm2.updateItemsPerRegion(99)
        XCTAssertEqual(libraryStore.dailyPicksPerRegionCount, 5)

        // 5. Resetting today batch returns cleanly to Batch 1; clearing cache resets snapshot.
        vm2.resetTodayBatch()
        XCTAssertEqual(vm2.snapshot?.batchIndex, 1)
        vm2.clearLocalCache()
        XCTAssertNil(vm2.snapshot)

        // 6. MineSearchCatalog indexes 「每日必看」.
        XCTAssertTrue(MineSearchCatalog.search("每日必看").contains(where: { $0.route == .homeAndSearchSettings }))
    }

    func testSignedInPipelineRunsBothStagesConcurrentlyWithoutTaskGroupAndDegradesPartialSignalFailures() async throws {
        let mockAPI = MockDailyPicksAPIClient(failWeekly: true, failFavorites: true, includeSignedInSignals: true)
        let result = try await DailyPicksPipeline.fetchAndGenerate(
            api: mockAPI,
            dayKey: "2025-12-15",
            isSignedIn: true,
            accountMID: 88,
            localWatchedBVIDs: ["BV1pop1"],
            blockedOwnerMIDs: [],
            excludedBVIDs: [],
            previousBatchIndex: 0,
            configuration: DailyPicksScoringConfiguration(),
            now: Self.fixedNow)

        XCTAssertEqual(result.snapshot.todayPicks.count, 6)
        XCTAssertFalse(result.snapshot.regionSections.isEmpty)
        XCTAssertEqual(result.snapshot.profileSummary.historySampleCount, 1)
        XCTAssertEqual(result.snapshot.profileSummary.followingCount, 1)
        XCTAssertTrue(result.snapshot.degradedSources.contains("收藏夹"))
        XCTAssertTrue(result.snapshot.degradedSources.contains("每周必看"))
        XCTAssertFalse(result.snapshot.allDisplayedVideos.contains(where: { $0.video.bvid == "BV1pop1" }))
        let relatedCount = await mockAPI.relatedFetchCount
        XCTAssertEqual(relatedCount, 1)
    }

    func testPerSourceTimeoutDegradesSlowSourceWithoutStallingFastSources() async throws {
        let mockAPI = MockDailyPicksAPIClient(failWeekly: false, weeklyDelayNanoseconds: 3_000_000_000)
        let startedAt = Date()
        let result = try await DailyPicksPipeline.fetchAndGenerate(
            api: mockAPI,
            dayKey: "2025-12-15",
            isSignedIn: false,
            accountMID: nil,
            localWatchedBVIDs: [],
            blockedOwnerMIDs: [],
            excludedBVIDs: [],
            previousBatchIndex: 0,
            configuration: DailyPicksScoringConfiguration(),
            timeouts: DailyPicksPipelineTimeouts(signalSourceSeconds: 0.15, candidateSourceSeconds: 0.15),
            now: Self.fixedNow)
        let elapsed = Date().timeIntervalSince(startedAt)

        XCTAssertLessThan(elapsed, 1.5)
        XCTAssertEqual(result.snapshot.todayPicks.count, 6)
        XCTAssertTrue(result.snapshot.degradedSources.contains("每周必看"))
    }

    func testSignalCacheReusesFreshSignalsAndRefreshesWhenExpiredOrBypassed() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DailyPicksSignalCacheTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let diskStore = DailyPicksDiskStore(directoryURL: tempDir)
        let mockAPI = MockDailyPicksAPIClient(failWeekly: false, includeSignedInSignals: true)

        let first = try await DailyPicksPipeline.fetchAndGenerate(
            api: mockAPI,
            dayKey: "2025-12-15",
            isSignedIn: true,
            accountMID: 88,
            localWatchedBVIDs: [],
            blockedOwnerMIDs: [],
            excludedBVIDs: [],
            previousBatchIndex: 0,
            configuration: DailyPicksScoringConfiguration(),
            now: Self.fixedNow)
        let signalCache = try XCTUnwrap(first.signalCache)
        diskStore.save(snapshot: first.snapshot, poolCache: first.poolCache, signalCache: signalCache)
        let historyAfterFirst = await mockAPI.historyFetchCount
        XCTAssertEqual(historyAfterFirst, 1)

        // 2 hours later: fresh 6h signal cache is loaded and reused without calling history API again.
        let twoHoursLater = Self.fixedNow.addingTimeInterval(2 * 3600)
        let loadedFresh = diskStore.loadFreshSignalCache(accountMID: 88, isSignedIn: true, now: twoHoursLater)
        XCTAssertNotNil(loadedFresh)
        _ = try await DailyPicksPipeline.fetchAndGenerate(
            api: mockAPI,
            dayKey: "2025-12-16",
            isSignedIn: true,
            accountMID: 88,
            localWatchedBVIDs: [],
            blockedOwnerMIDs: [],
            cachedSignalCache: loadedFresh,
            excludedBVIDs: [],
            previousBatchIndex: 0,
            configuration: DailyPicksScoringConfiguration(),
            now: twoHoursLater)
        let historyAfterCachedReuse = await mockAPI.historyFetchCount
        XCTAssertEqual(historyAfterCachedReuse, 1)

        // 7 hours later: signal cache expired -> loadFreshSignalCache returns nil.
        let sevenHoursLater = Self.fixedNow.addingTimeInterval(7 * 3600)
        XCTAssertNil(diskStore.loadFreshSignalCache(accountMID: 88, isSignedIn: true, now: sevenHoursLater))
    }

    @MainActor func testNegativeFeedbackDislikeReduceRegionAndResetPersistAndRescoreInPlace() async throws {
        let suiteName = "cc.bili.tests.dailyPicks.feedback.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DailyPicksFeedbackTests-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(
            keychain: KeychainStore(service: "cc.bili.tests.dp.fb.\(UUID().uuidString)", defaults: defaults))
        let diskStore = DailyPicksDiskStore(directoryURL: tempDir)
        let mockAPI = MockDailyPicksAPIClient(failWeekly: false)

        let vm = DailyPicksViewModel(
            api: mockAPI, libraryStore: libraryStore, sessionStore: sessionStore, diskStore: diskStore,
            nowProvider: { Self.fixedNow })
        await vm.loadIfNeeded()

        let initial = try XCTUnwrap(vm.snapshot)
        let firstPick = try XCTUnwrap(initial.todayPicks.first)
        let anchors = DailyPicksAnchorItem.items(for: initial)
        XCTAssertEqual(anchors.first?.id, DailyPicksAnchorItem.todayID)
        let expectedAnchorCount =
            (initial.todayPicks.isEmpty ? 0 : 1) + (initial.growthPicks.isEmpty ? 0 : 1) + initial.regionSections.count
        XCTAssertEqual(anchors.count, expectedAnchorCount)
        if !initial.growthPicks.isEmpty {
            XCTAssertTrue(anchors.contains(where: { $0.id == DailyPicksAnchorItem.growthID }))
        }

        // 1. Dislike removes the video in-place without advancing batchIndex and persists to disk.
        vm.dislikeVideo(firstPick.videoItem)
        let afterDislike = try XCTUnwrap(vm.snapshot)
        XCTAssertEqual(afterDislike.batchIndex, initial.batchIndex)
        XCTAssertFalse(afterDislike.allDisplayedVideos.contains(where: { $0.video.bvid == firstPick.video.bvid }))
        XCTAssertTrue(diskStore.loadNegativeFeedback().dislikedBVIDSet.contains(firstPick.video.bvid))

        // 2. Penalizing the top region twice suppresses it from leading region sections.
        let topRegionSection = try XCTUnwrap(afterDislike.regionSections.first)
        let sampleInTopRegion = try XCTUnwrap(topRegionSection.items.first)
        XCTAssertEqual(vm.regionTitle(for: sampleInTopRegion.videoItem), topRegionSection.title)
        vm.reduceRegion(for: sampleInTopRegion.videoItem)
        vm.reduceRegion(for: sampleInTopRegion.videoItem)
        let afterRegionPenalty = try XCTUnwrap(vm.snapshot)
        XCTAssertNotEqual(afterRegionPenalty.regionSections.first?.regionID, topRegionSection.regionID)

        // 3. Local UP block syncs with LibraryStore and removes that UP immediately.
        let targetVideo = try XCTUnwrap(afterRegionPenalty.todayPicks.first)
        let owner = try XCTUnwrap(targetVideo.videoItem.owner)
        vm.blockOwnerLocally(owner)
        XCTAssertTrue(libraryStore.blockedHomeRecommendationUPMIDs.contains(Int64(owner.mid)))
        XCTAssertFalse(
            vm.snapshot?.allDisplayedVideos.contains(where: { $0.video.ownerMID == owner.mid }) ?? true)

        // 4. Clearing daily cache preserves user negative feedback; resetting feedback clears it.
        vm.clearLocalCache()
        XCTAssertNil(vm.snapshot)
        XCTAssertFalse(diskStore.loadNegativeFeedback().isEmpty)
        vm.resetNegativeFeedback()
        XCTAssertTrue(vm.negativeFeedback.isEmpty)
        XCTAssertTrue(diskStore.loadNegativeFeedback().isEmpty)

        // 5. Context menu policy recognizes localNegativeFeedback.
        let menuActions = HomeVideoCardMenuActions(
            canAddWatchLater: false, addToWatchLater: { _ in }, openOwnerSpace: { _ in }, onCopyText: { _, _ in },
            localNegativeFeedback: HomeVideoCardLocalFeedbackActions(dislikeVideo: { _ in }))
        XCTAssertTrue(
            HomeVideoCardContextMenuPolicy.hasAnyMenuAction(
                for: firstPick.videoItem, cardMenuActions: menuActions, recommendationFeedback: nil))
    }

    func testGrowthCalculatorMeasures24hDeltaWhenBaselineExistsAndFallsBackToEstimate() throws {
        let now = Self.fixedNow
        let candidate = Self.makeCandidate(
            bvid: "BV1grow1", tid: 188, ownerMID: 10, views: 58_000, fav: 2_500, sources: [.popular])

        // 18 hours ago baseline (+18,000 views -> annualized 24,000 / 24h)
        let measuredSamples = [
            DailyPicksStatSample(
                bvid: "BV1grow1", capturedAt: now.addingTimeInterval(-18 * 3600),
                view: 40_000, favorite: 1_900, reply: 40, coin: 800, like: 3_000)
        ]
        let measured = try XCTUnwrap(
            DailyPicksGrowthCalculator.compute(for: candidate, samples: measuredSamples, now: now))
        XCTAssertFalse(measured.isEstimated)
        XCTAssertEqual(measured.viewDeltaPer24h, 24_000, accuracy: 1.0)
        XCTAssertTrue(measured.badgeText.hasPrefix("24h +2.4万"))

        // Only 2 hours old (< 12h): falls back to estimated daily velocity.
        let tooRecentSamples = [
            DailyPicksStatSample(
                bvid: "BV1grow1", capturedAt: now.addingTimeInterval(-2 * 3600),
                view: 55_000, favorite: 2_400, reply: 75, coin: 2_000, like: 4_800)
        ]
        let estimated = try XCTUnwrap(
            DailyPicksGrowthCalculator.compute(for: candidate, samples: tooRecentSamples, now: now))
        XCTAssertTrue(estimated.isEstimated)
        XCTAssertTrue(estimated.badgeText.contains("估算"))
    }

    func testStatSnapshotRecordingRetainsBaselineAndSeparatesGrowthBoardWithoutDuplicates() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DailyPicksGrowthStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = DailyPicksDiskStore(directoryURL: tempDir)
        let baselineTime = Self.fixedNow.addingTimeInterval(-24 * 3600)
        let baselineCandidates = (1...24).map { idx in
            Self.makeCandidate(
                bvid: "BV1gb\(idx)", tid: [188, 36, 4, 160][idx % 4], ownerMID: 100 + idx,
                views: 50_000, fav: 2_000, sources: [.popular])
        }
        _ = store.recordStatSnapshots(from: baselineCandidates, now: baselineTime)

        let currentCandidates = (1...24).map { idx in
            Self.makeCandidate(
                bvid: "BV1gb\(idx)", tid: [188, 36, 4, 160][idx % 4], ownerMID: 100 + idx,
                views: 50_000 + idx * 4_000, fav: 2_000 + idx * 250, sources: [.popular])
        }
        let snapshots = store.recordStatSnapshots(from: currentCandidates, now: Self.fixedNow)
        XCTAssertEqual(snapshots["BV1gb24"]?.count, 2)

        let result = DailyPicksScoringEngine.generateSnapshot(
            dayKey: "2025-12-15",
            accountMID: nil,
            isSignedIn: false,
            candidates: currentCandidates,
            profile: .empty,
            statSnapshots: snapshots,
            configuration: DailyPicksScoringConfiguration(todayPickCount: 6, growthPickCount: 6, itemsPerRegion: 3),
            now: Self.fixedNow)

        XCTAssertEqual(result.todayPicks.count, 6)
        XCTAssertEqual(result.growthPicks.count, 6)
        XCTAssertTrue(result.hasMeasuredGrowthSnapshots)
        XCTAssertTrue(result.growthPicks.allSatisfy { $0.growthMetric?.isEstimated == false })

        let todayIDs = Set(result.todayPicks.map(\.video.bvid))
        let growthIDs = Set(result.growthPicks.map(\.video.bvid))
        let sectionIDs = Set(result.regionSections.flatMap { $0.items.map(\.video.bvid) })
        XCTAssertTrue(todayIDs.isDisjoint(with: growthIDs))
        XCTAssertTrue(todayIDs.isDisjoint(with: sectionIDs))
        XCTAssertTrue(growthIDs.isDisjoint(with: sectionIDs))
    }

    func testRealTagSamplingEnrichesProfileInsightsAndDrivesTagMatchReason() async throws {
        let mockAPI = MockDailyPicksAPIClient(
            failWeekly: false, includeSignedInSignals: true,
            videoTagsByBVID: [
                "BV1seedHist": ["SwiftUI", "iOS开发"],
                "BV1pop1": ["SwiftUI", "性能优化"],
            ])

        let result = try await DailyPicksPipeline.fetchAndGenerate(
            api: mockAPI,
            dayKey: "2025-12-15",
            isSignedIn: true,
            accountMID: 88,
            localWatchedBVIDs: [],
            blockedOwnerMIDs: [],
            excludedBVIDs: [],
            previousBatchIndex: 0,
            configuration: DailyPicksScoringConfiguration(),
            now: Self.fixedNow)

        let insights = try XCTUnwrap(result.snapshot.profileSummary.insights)
        XCTAssertGreaterThanOrEqual(insights.realTagSampledCount, 1)
        XCTAssertTrue(insights.topTags.contains(where: { $0.name == "SwiftUI" && $0.isRealTag }))
        XCTAssertEqual(insights.hourlyDistribution.count, 24)
        XCTAssertEqual(insights.hourlyDistribution.reduce(0, +), 1)
        XCTAssertEqual(insights.averageCompletionRate ?? 0, 0.85, accuracy: 0.01)
        XCTAssertFalse(insights.regionBreakdown.isEmpty)
        XCTAssertFalse(insights.topOwners.isEmpty)
        XCTAssertEqual(result.newlyFetchedTags["BV1seedHist"], ["SwiftUI", "iOS开发"])

        let tagCallsAfterFirst = await mockAPI.tagFetchCount
        XCTAssertGreaterThan(tagCallsAfterFirst, 0)

        // When tags are already cached in videoTagCache, re-running skips already-cached BVIDs.
        let cachedTags = Dictionary(
            uniqueKeysWithValues: (["BV1seedHist"] + result.poolCache.candidates.map(\.bvid)).map { ($0, ["SwiftUI"]) })
        _ = try await DailyPicksPipeline.fetchAndGenerate(
            api: mockAPI,
            dayKey: "2025-12-16",
            isSignedIn: true,
            accountMID: 88,
            localWatchedBVIDs: [],
            blockedOwnerMIDs: [],
            cachedVideoTags: cachedTags,
            excludedBVIDs: [],
            previousBatchIndex: 0,
            configuration: DailyPicksScoringConfiguration(),
            now: Self.fixedNow)
        let tagCallsAfterCached = await mockAPI.tagFetchCount
        XCTAssertEqual(tagCallsAfterCached, tagCallsAfterFirst)
    }

    @MainActor func testProfileWindowFilteringAndTagOrRegionMuteTogglesRescoreInPlace() async throws {
        let suiteName = "cc.bili.tests.dailyPicks.profileSheet.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DailyPicksProfileSheetTests-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(
            keychain: KeychainStore(service: "cc.bili.tests.dp.ps.\(UUID().uuidString)", defaults: defaults))
        let diskStore = DailyPicksDiskStore(directoryURL: tempDir)
        let mockAPI = MockDailyPicksAPIClient(failWeekly: false, includeSignedInSignals: true)

        let vm = DailyPicksViewModel(
            api: mockAPI, libraryStore: libraryStore, sessionStore: sessionStore, diskStore: diskStore,
            nowProvider: { Self.fixedNow })
        await vm.loadIfNeeded()

        // Toggle tag mute on & off and verify persistence
        vm.toggleTagMute("SwiftUI")
        XCTAssertTrue(vm.negativeFeedback.isTagMuted("SwiftUI"))
        XCTAssertTrue(diskStore.loadNegativeFeedback().isTagMuted("SwiftUI"))
        vm.toggleTagMute("SwiftUI")
        XCTAssertFalse(vm.negativeFeedback.isTagMuted("SwiftUI"))

        // Toggle region penalty on & off
        vm.toggleRegionPenalty(regionID: 188, title: "科技")
        XCTAssertTrue(vm.negativeFeedback.isRegionPenalized(188))
        vm.toggleRegionPenalty(regionID: 188, title: "科技")
        XCTAssertFalse(vm.negativeFeedback.isRegionPenalized(188))

        // Verify window filtering respects 7d vs 90d lookback cleanly.
        let recentSignal = DailyPicksSignalEntry(
            bvid: "BV1w1", aid: 1, title: "本周科技", ownerMID: 1, ownerName: "UP1", tid: 188, tname: "科技",
            duration: 300, timestamp: Self.fixedNow.addingTimeInterval(-2 * 86_400), completionRatio: 0.9,
            kind: .history, tags: ["SwiftUI"])
        let oldSignal = DailyPicksSignalEntry(
            bvid: "BV1w2", aid: 2, title: "上月游戏", ownerMID: 2, ownerName: "UP2", tid: 4, tname: "游戏",
            duration: 500, timestamp: Self.fixedNow.addingTimeInterval(-45 * 86_400), completionRatio: 0.8,
            kind: .history, tags: ["单机游戏"])
        let weekProfile = DailyPicksProfileBuilder.build(
            from: [recentSignal, oldSignal], lookbackDays: DailyPicksProfileWindow.week.lookbackDays, now: Self.fixedNow)
        let allProfile = DailyPicksProfileBuilder.build(
            from: [recentSignal, oldSignal], lookbackDays: DailyPicksProfileWindow.all.lookbackDays, now: Self.fixedNow)
        XCTAssertEqual(weekProfile.summary.historySampleCount, 1)
        XCTAssertEqual(allProfile.summary.historySampleCount, 2)
    }

    private static func makeCandidate(
        bvid: String,
        tid: Int,
        ownerMID: Int,
        views: Int,
        fav: Int,
        sources: [DailyPicksSourceKind],
        rank: Int? = nil,
        isChargingExclusive: Bool = false
    ) -> DailyPicksCandidate {
        let video = VideoItem(
            bvid: bvid, aid: abs(bvid.hashValue % 100_000) + 1, title: "测试视频 \(bvid)", pic: nil, desc: nil,
            duration: 540, pubdate: Int(fixedNow.timeIntervalSince1970) - 3600 * 24,
            owner: VideoOwner(mid: ownerMID, name: "UP \(ownerMID)", face: nil),
            stat: VideoStat(view: views, danmaku: 120, reply: 80, like: fav * 2, coin: fav, favorite: fav),
            cid: 1, pages: nil, dimension: nil, isChargingExclusive: isChargingExclusive)
        return DailyPicksCandidate(
            video: DailyPicksStoredVideo(video: video), tid: tid, tname: DailyPicksRegion.primary(for: tid)?.title,
            sources: sources, rankPosition: rank, weeklyIssueTitle: nil)
    }
}

private actor MockDailyPicksAPIClient: DailyPicksAPIClientProtocol {
    private(set) var popularFetchCount = 0
    private(set) var historyFetchCount = 0
    private(set) var relatedFetchCount = 0
    private(set) var tagFetchCount = 0
    let failWeekly: Bool
    let failFavorites: Bool
    let includeSignedInSignals: Bool
    let weeklyDelayNanoseconds: UInt64
    let videoTagsByBVID: [String: [String]]

    init(
        failWeekly: Bool,
        failFavorites: Bool = false,
        includeSignedInSignals: Bool = false,
        weeklyDelayNanoseconds: UInt64 = 0,
        videoTagsByBVID: [String: [String]] = [:]
    ) {
        self.failWeekly = failWeekly
        self.failFavorites = failFavorites
        self.includeSignedInSignals = includeSignedInSignals
        self.weeklyDelayNanoseconds = weeklyDelayNanoseconds
        self.videoTagsByBVID = videoTagsByBVID
    }

    func fetchDailyPicksHistorySignals(maxPages: Int, pageSize: Int) async throws -> [DailyPicksSignalEntry] {
        historyFetchCount += 1
        guard includeSignedInSignals else { return [] }
        return [
            DailyPicksSignalEntry(
                bvid: "BV1seedHist", aid: 77, title: "Swift 架构设计实战",
                ownerMID: 8188, ownerName: "科技导师", tid: 188, tname: "科技", duration: 600,
                timestamp: Date(timeIntervalSince1970: 1_765_750_000), completionRatio: 0.85, kind: .history)
        ]
    }
    func fetchDailyPicksFavoriteSignals(limit: Int) async throws -> [DailyPicksSignalEntry] {
        if failFavorites { throw BiliAPIError.missingPayload }
        return []
    }
    func fetchDailyPicksWatchLaterSignals() async throws -> [DailyPicksSignalEntry] { [] }
    func fetchDailyPicksFollowingSignals() async throws -> [DailyPicksSignalEntry] {
        guard includeSignedInSignals else { return [] }
        return [
            DailyPicksSignalEntry(
                bvid: nil, aid: nil, title: "榜UP 1",
                ownerMID: 8000 + 188 * 100 + 1, ownerName: "榜UP 1", tid: nil, tname: nil, duration: nil,
                timestamp: Date(timeIntervalSince1970: 1_765_800_000), completionRatio: nil, kind: .following)
        ]
    }

    func fetchDailyPicksPopularCandidates(pages: Int) async throws -> [DailyPicksCandidate] {
        popularFetchCount += 1
        let regions = [188, 36, 4, 160, 181]
        var list: [DailyPicksCandidate] = []
        for idx in 1...40 {
            let tid = regions[idx % regions.count]
            let bvid = "BV1pop\(idx)"
            let video = VideoItem(
                bvid: bvid, aid: 1000 + idx, title: "热门精选 \(idx)", pic: nil, desc: nil,
                duration: 420, pubdate: 1_765_700_000,
                owner: VideoOwner(mid: 5000 + idx, name: "作者 \(idx)", face: nil),
                stat: VideoStat(view: 200_000 + idx * 1000, danmaku: 200, reply: 100, like: 12_000, coin: 4_000, favorite: 8_000),
                cid: 1, pages: nil, dimension: nil)
            list.append(
                DailyPicksCandidate(
                    video: DailyPicksStoredVideo(video: video), tid: tid,
                    tname: DailyPicksRegion.primary(for: tid)?.title, sources: [.popular], rankPosition: nil,
                    weeklyIssueTitle: nil))
        }
        return list
    }

    func fetchDailyPicksRankingCandidates(regionID: Int, limit: Int) async throws -> [DailyPicksCandidate] {
        let tid = regionID > 0 ? regionID : 188
        return (1...12).map { idx in
            let bvid = "BV1rank\(regionID)_\(idx)"
            let video = VideoItem(
                bvid: bvid, aid: 2000 + regionID * 100 + idx, title: "榜单推荐 \(regionID)-\(idx)", pic: nil, desc: nil,
                duration: 500, pubdate: 1_765_750_000,
                owner: VideoOwner(mid: 8000 + regionID * 100 + idx, name: "榜UP \(idx)", face: nil),
                stat: VideoStat(view: 400_000, danmaku: 500, reply: 200, like: 25_000, coin: 12_000, favorite: 15_000),
                cid: 1, pages: nil, dimension: nil)
            return DailyPicksCandidate(
                video: DailyPicksStoredVideo(video: video), tid: tid,
                tname: DailyPicksRegion.primary(for: tid)?.title, sources: [.ranking(regionID: regionID)],
                rankPosition: idx, weeklyIssueTitle: nil)
        }
    }

    func fetchDailyPicksWeeklyMustWatchCandidates() async throws -> [DailyPicksCandidate] {
        if weeklyDelayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: weeklyDelayNanoseconds)
        }
        if failWeekly { throw BiliAPIError.missingPayload }
        return []
    }

    func fetchDailyPicksRecommendCandidates(limit: Int) async throws -> [DailyPicksCandidate] { [] }
    func fetchDailyPicksRelatedCandidates(seedBVID: String, limit: Int) async throws -> [DailyPicksCandidate] {
        relatedFetchCount += 1
        return []
    }
    func fetchDailyPicksVideoTags(aid: Int?, bvid: String?) async throws -> [String] {
        tagFetchCount += 1
        if let bvid, let tags = videoTagsByBVID[bvid] {
            return tags
        }
        return []
    }
    func addDailyPickToWatchLater(aid: Int) async throws {}
}
