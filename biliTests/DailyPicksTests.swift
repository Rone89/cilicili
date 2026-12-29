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
        XCTAssertFalse(initial.todayPicks.isEmpty)
        XCTAssertFalse(initial.regionSections.isEmpty)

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

    func testWeekIntervalUsesMondayToSundayAndComputesISOWeekKeys() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))

        // 2025-12-17 is Wednesday in ISO week 2025-W51 (Mon Dec 15 – Sun Dec 21)
        let wednesday = try XCTUnwrap(utc.date(from: DateComponents(year: 2025, month: 12, day: 17, hour: 15)))
        let monday = try XCTUnwrap(utc.date(from: DateComponents(year: 2025, month: 12, day: 15, hour: 0)))
        let sundayNight = try XCTUnwrap(utc.date(from: DateComponents(year: 2025, month: 12, day: 21, hour: 23, minute: 30)))
        let nextMonday = try XCTUnwrap(utc.date(from: DateComponents(year: 2025, month: 12, day: 22, hour: 0)))

        let week = DailyPicksWeekInterval.currentWeek(for: wednesday, calendar: utc)
        XCTAssertEqual(week.weekKey, "2025-W51")
        XCTAssertEqual(week.startDate, monday)
        XCTAssertEqual(week.endDate, nextMonday)
        XCTAssertEqual(week.displayRange, "12月15日 – 12月21日")
        XCTAssertTrue(week.contains(monday))
        XCTAssertTrue(week.contains(sundayNight))
        XCTAssertFalse(week.contains(nextMonday))

        let sundayWeek = DailyPicksWeekInterval.currentWeek(for: sundayNight, calendar: utc)
        XCTAssertEqual(sundayWeek, week)

        let prev = DailyPicksWeekInterval.previousCompleteWeek(relativeTo: wednesday, calendar: utc)
        XCTAssertEqual(prev.weekKey, "2025-W50")
        XCTAssertEqual(prev.displayRange, "12月8日 – 12月14日")

        let recentThree = DailyPicksWeekInterval.recentCompleteWeeks(count: 3, relativeTo: wednesday, calendar: utc)
        XCTAssertEqual(recentThree.map(\.weekKey), ["2025-W48", "2025-W49", "2025-W50"])
    }

    func testWeeklyReportBuilderBackfillsComputesDeltasNewTagsAndRetainsMax12Weeks() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let anchorNow = try XCTUnwrap(utc.date(from: DateComponents(year: 2025, month: 12, day: 17, hour: 12)))

        // Build 14 consecutive completed weeks of history signals for account 88
        let fourteenWeeks = DailyPicksWeekInterval.recentCompleteWeeks(count: 14, relativeTo: anchorNow, calendar: utc)
        var signals: [DailyPicksSignalEntry] = [
            DailyPicksSignalEntry(
                bvid: nil, aid: nil, title: "常看UP", ownerMID: 1001, ownerName: "常看UP",
                tid: nil, tname: nil, duration: nil, timestamp: anchorNow, completionRatio: nil, kind: .following)
        ]

        for (weekIdx, interval) in fourteenWeeks.enumerated() {
            let isLatestComplete = weekIdx == fourteenWeeks.count - 1
            let isPriorComplete = weekIdx == fourteenWeeks.count - 2
            let videoCount = isLatestComplete ? 4 : (isPriorComplete ? 2 : 1)
            for itemIdx in 0..<videoCount {
                let dayOffset = itemIdx % 7
                let ts = interval.startDate.addingTimeInterval(TimeInterval(dayOffset * 86_400 + 20 * 3600))
                let tid = isLatestComplete ? 188 : (isPriorComplete ? 36 : 4)
                let tname = isLatestComplete ? "科技" : (isPriorComplete ? "知识" : "游戏")
                let tags = isLatestComplete ? ["SwiftUI", "AI工程"] : (isPriorComplete ? ["经济学"] : ["单机游戏"])
                signals.append(
                    DailyPicksSignalEntry(
                        bvid: "BV1wk\(weekIdx)_\(itemIdx)",
                        aid: weekIdx * 100 + itemIdx + 1,
                        title: "第\(weekIdx)周视频\(itemIdx)",
                        ownerMID: itemIdx == 0 ? 1001 : 2000 + itemIdx,
                        ownerName: itemIdx == 0 ? "常看UP" : "UP\(itemIdx)",
                        tid: tid,
                        tname: tname,
                        duration: 600,
                        timestamp: ts,
                        completionRatio: isLatestComplete ? 0.90 : 0.60,
                        kind: .history,
                        tags: tags))
            }
        }

        // Include an archived report belonging to another account (99) to verify cross-account preservation.
        let otherAccountReport = try XCTUnwrap(
            DailyPicksWeeklyReportBuilder.buildReport(
                for: fourteenWeeks[13], signals: signals, previousReport: nil, accountMID: 99,
                isInProgressPreview: false, calendar: utc, now: anchorNow))

        let reconciled = DailyPicksWeeklyReportBuilder.reconcileArchivedReports(
            existingReports: [otherAccountReport],
            signals: signals,
            accountMID: 88,
            maxWeeks: 12,
            backfillWeeks: 12,
            calendar: utc,
            now: anchorNow)

        let account88Reports = reconciled.filter { $0.accountMID == 88 }
        XCTAssertEqual(account88Reports.count, 12)
        XCTAssertTrue(reconciled.contains(where: { $0.accountMID == 99 }))

        // Newest report is W50 with 4 videos vs W49's 2 videos (+2 delta, +30% completion delta)
        let latest = try XCTUnwrap(account88Reports.first)
        XCTAssertEqual(latest.weekKey, "2025-W50")
        XCTAssertEqual(latest.watchedVideoCount, 4)
        XCTAssertEqual(latest.watchedCountDelta, 2)
        XCTAssertEqual(latest.completionRateDelta ?? 0, 0.30, accuracy: 0.01)
        XCTAssertEqual(latest.activeDaysCount, 4)
        XCTAssertEqual(latest.dailyCounts.reduce(0, +), 4)
        XCTAssertEqual(latest.topRegions.first?.regionID, 188)
        XCTAssertGreaterThan(latest.topRegions.first?.shareDelta ?? 0, 0.5)
        XCTAssertTrue(latest.topTags.contains(where: { $0.name == "SwiftUI" && $0.isNew && $0.isRealTag }))
        XCTAssertEqual(latest.topOwners.first?.mid, 1001)
        XCTAssertEqual(latest.topOwners.first?.isFollowed, true)
    }

    func testDiskStoreMerges90DayHistoryTracksUnreadWeeklyReportAndRoundTripsBackupJSON() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let anchorNow = try XCTUnwrap(utc.date(from: DateComponents(year: 2025, month: 12, day: 17, hour: 12)))
        let prevWeek = DailyPicksWeekInterval.previousCompleteWeek(relativeTo: anchorNow, calendar: utc)

        let dirA = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DailyPicksBackupA-\(UUID().uuidString)", isDirectory: true)
        let dirB = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DailyPicksBackupB-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }

        let storeA = DailyPicksDiskStore(directoryURL: dirA)
        _ = storeA.mergeVideoTags(["BV1histPrev": ["SwiftUI", "并发"]])
        var feedback = DailyPicksNegativeFeedback.empty
        feedback.recordDislike(bvid: "BV1skipMe", ownerMID: 555, keywords: ["标题党"])
        storeA.saveNegativeFeedback(feedback)
        _ = storeA.recordStatSnapshots(
            from: [Self.makeCandidate(bvid: "BV1snap1", tid: 188, ownerMID: 1, views: 12_000, fav: 400, sources: [.popular])],
            now: anchorNow)

        let prevSignal = DailyPicksSignalEntry(
            bvid: "BV1histPrev", aid: 101, title: "上周精选", ownerMID: 10, ownerName: "UP10",
            tid: 188, tname: "科技", duration: 600,
            timestamp: prevWeek.startDate.addingTimeInterval(2 * 86_400 + 3600),
            completionRatio: 0.88, kind: .history)
        let expiredSignal = DailyPicksSignalEntry(
            bvid: "BV1expired", aid: 102, title: "超期历史", ownerMID: 11, ownerName: "UP11",
            tid: 4, tname: "游戏", duration: 400,
            timestamp: anchorNow.addingTimeInterval(-120 * 86_400),
            completionRatio: 0.7, kind: .history)

        let reports = storeA.mergeHistoryAndReconcileWeeklyReports(
            incomingSignals: [prevSignal, expiredSignal], accountMID: 88, calendar: utc, now: anchorNow)
        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(reports.first?.weekKey, prevWeek.weekKey)
        // Expired >90d signal is pruned; retained signal is enriched from local videoTagCache
        let archivedHistory = storeA.loadArchivedHistorySignals()
        XCTAssertEqual(archivedHistory.count, 1)
        XCTAssertEqual(archivedHistory.first?.tags, ["SwiftUI", "并发"])

        // Unread indicator flips false after viewing latest week
        XCTAssertTrue(storeA.hasUnreadWeeklyReport(accountMID: 88))
        storeA.markWeeklyReportViewed(weekKey: prevWeek.weekKey)
        XCTAssertFalse(storeA.hasUnreadWeeklyReport(accountMID: 88))

        // Export JSON backup and restore into a brand-new disk store
        let archive = storeA.exportBackupArchive(appVersion: "2.2.1", now: anchorNow)
        let jsonData = try archive.encodeJSONData()
        let decoded = try DailyPicksBackupArchive.decodeJSONData(jsonData)
        XCTAssertEqual(decoded.formatVersion, DailyPicksBackupArchive.currentFormatVersion)
        XCTAssertEqual(decoded.weeklyReports.count, 1)

        let storeB = DailyPicksDiskStore(directoryURL: dirB)
        let summary = storeB.importBackupArchive(decoded, now: anchorNow)
        XCTAssertEqual(summary.weeklyReportCount, 1)
        XCTAssertEqual(summary.historySignalCount, 1)
        XCTAssertEqual(summary.snapshotBVIDCount, 1)
        XCTAssertEqual(summary.tagBVIDCount, 1)
        XCTAssertGreaterThanOrEqual(summary.negativeAdjustmentCount, 1)
        XCTAssertEqual(storeB.loadWeeklyReports(accountMID: 88).first?.weekKey, prevWeek.weekKey)
        XCTAssertTrue(storeB.loadNegativeFeedback().dislikedBVIDSet.contains("BV1skipMe"))
    }

    @MainActor func testViewModelWeeklyPreviewMarksViewedImportsBackupAndClearsAllLocalData() async throws {
        let suiteA = "cc.bili.tests.dailyPicks.wkA.\(UUID().uuidString)"
        let suiteB = "cc.bili.tests.dailyPicks.wkB.\(UUID().uuidString)"
        let defaultsA = UserDefaults(suiteName: suiteA)!
        let defaultsB = UserDefaults(suiteName: suiteB)!
        defaultsA.removePersistentDomain(forName: suiteA)
        defaultsB.removePersistentDomain(forName: suiteB)
        let dirA = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DailyPicksVMWkA-\(UUID().uuidString)", isDirectory: true)
        let dirB = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DailyPicksVMWkB-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }

        let now = Self.fixedNow
        let currentWeek = DailyPicksWeekInterval.currentWeek(for: now)
        let prevWeek = DailyPicksWeekInterval.previousCompleteWeek(relativeTo: now)

        let keychainA = KeychainStore.inMemory(service: "cc.bili.tests.dp.wkA.\(UUID().uuidString)")
        try keychainA.save("mock-sess-88", for: "SESSDATA")
        try keychainA.save("DedeUserID=88; SESSDATA=mock-sess-88", for: "LOGIN_COOKIE_HEADER")
        let sessionA = SessionStore(keychain: keychainA)

        let keychainB = KeychainStore.inMemory(service: "cc.bili.tests.dp.wkB.\(UUID().uuidString)")
        try keychainB.save("mock-sess-88", for: "SESSDATA")
        try keychainB.save("DedeUserID=88; SESSDATA=mock-sess-88", for: "LOGIN_COOKIE_HEADER")
        let sessionB = SessionStore(keychain: keychainB)

        let extraHistory: [DailyPicksSignalEntry] = [
            DailyPicksSignalEntry(
                bvid: "BV1currWk1", aid: 901, title: "本周前沿科技", ownerMID: 1001, ownerName: "科技导师",
                tid: 188, tname: "科技", duration: 600,
                timestamp: currentWeek.startDate.addingTimeInterval(3600 * 6),
                completionRatio: 0.92, kind: .history, tags: ["SwiftUI"]),
            DailyPicksSignalEntry(
                bvid: "BV1prevWk1", aid: 902, title: "上周深度科普", ownerMID: 2002, ownerName: "科普作者",
                tid: 36, tname: "知识", duration: 900,
                timestamp: prevWeek.startDate.addingTimeInterval(86_400 * 2 + 3600 * 10),
                completionRatio: 0.80, kind: .history, tags: ["物理"]),
        ]

        let mockAPI = MockDailyPicksAPIClient(
            failWeekly: false, includeSignedInSignals: true, extraHistorySignals: extraHistory)
        let vmA = DailyPicksViewModel(
            api: mockAPI, libraryStore: LibraryStore(userDefaults: defaultsA), sessionStore: sessionA,
            diskStore: DailyPicksDiskStore(directoryURL: dirA), nowProvider: { now })

        await vmA.loadIfNeeded()

        XCTAssertEqual(vmA.archivedWeeklyReports.count, 1)
        XCTAssertEqual(vmA.archivedWeeklyReports.first?.weekKey, prevWeek.weekKey)
        XCTAssertTrue(vmA.hasUnreadWeeklyReport)

        let preview = try XCTUnwrap(vmA.currentWeekPreviewReport())
        XCTAssertTrue(preview.isInProgressPreview)
        XCTAssertEqual(preview.weekKey, currentWeek.weekKey)
        XCTAssertGreaterThanOrEqual(vmA.allWeeklyReportsForDisplay.count, 2)

        vmA.markLatestWeeklyReportViewed()
        XCTAssertFalse(vmA.hasUnreadWeeklyReport)

        // Export JSON from vmA and import into empty vmB
        let exported = try vmA.exportBackupJSONData()
        let vmB = DailyPicksViewModel(
            api: mockAPI, libraryStore: LibraryStore(userDefaults: defaultsB), sessionStore: sessionB,
            diskStore: DailyPicksDiskStore(directoryURL: dirB), nowProvider: { now })
        XCTAssertTrue(vmB.archivedWeeklyReports.isEmpty)

        let importSummary = try vmB.importBackupJSONData(exported)
        XCTAssertEqual(importSummary.weeklyReportCount, 1)
        XCTAssertEqual(vmB.archivedWeeklyReports.first?.weekKey, prevWeek.weekKey)
        XCTAssertNotNil(vmB.currentWeekPreviewReport())

        // Clearing all local data removes snapshots, weekly reports, and unread flag
        vmB.clearAllLocalData()
        XCTAssertNil(vmB.snapshot)
        XCTAssertTrue(vmB.archivedWeeklyReports.isEmpty)
        XCTAssertFalse(vmB.hasUnreadWeeklyReport)
    }

    func testRecommendationStyleDiscoveryInjectsSerendipityPicksAndPopulatesScoreBreakdown() throws {
        let now = Self.fixedNow
        // Heavy affinity in 科技 (188) and 知识 (36); zero history in 音乐 (3) and 美食 (211)
        let profile = DailyPicksProfileBuilder.build(
            from: [
                DailyPicksSignalEntry(
                    bvid: "BV1affTech", aid: 1, title: "SwiftUI 实战", ownerMID: 10, ownerName: "科技UP",
                    tid: 188, tname: "科技", duration: 600,
                    timestamp: now.addingTimeInterval(-86_400), completionRatio: 0.92, kind: .history,
                    tags: ["SwiftUI"]),
                DailyPicksSignalEntry(
                    bvid: "BV1affKnow", aid: 2, title: "物理前沿", ownerMID: 11, ownerName: "知识UP",
                    tid: 36, tname: "知识", duration: 600,
                    timestamp: now.addingTimeInterval(-2 * 86_400), completionRatio: 0.88, kind: .history),
            ],
            now: now)

        var candidates: [DailyPicksCandidate] = []
        for idx in 1...6 {
            candidates.append(
                Self.makeCandidate(
                    bvid: "BV1t_\(idx)", tid: 188, ownerMID: 100 + idx, views: 350_000, fav: 20_000,
                    sources: [.ranking(regionID: 188), .popular], rank: idx))
            candidates.append(
                Self.makeCandidate(
                    bvid: "BV1k_\(idx)", tid: 36, ownerMID: 200 + idx, views: 320_000, fav: 18_000,
                    sources: [.ranking(regionID: 36)], rank: idx))
            candidates.append(
                Self.makeCandidate(
                    bvid: "BV1m_\(idx)", tid: 3, ownerMID: 300 + idx, views: 260_000, fav: 16_000,
                    sources: [.weekly, .popular], rank: idx))
            candidates.append(
                Self.makeCandidate(
                    bvid: "BV1f_\(idx)", tid: 211, ownerMID: 400 + idx, views: 240_000, fav: 15_000,
                    sources: [.popular]))
        }

        let focused = DailyPicksScoringEngine.generateSnapshot(
            dayKey: "2025-12-15", accountMID: 88, isSignedIn: true, candidates: candidates, profile: profile,
            configuration: DailyPicksScoringConfiguration(todayPickCount: 6, growthPickCount: 0, recommendationStyle: .focused),
            now: now)
        let discovery = DailyPicksScoringEngine.generateSnapshot(
            dayKey: "2025-12-15", accountMID: 88, isSignedIn: true, candidates: candidates, profile: profile,
            configuration: DailyPicksScoringConfiguration(todayPickCount: 6, growthPickCount: 0, recommendationStyle: .discovery),
            now: now)

        let focusedFirstBreakdown = try XCTUnwrap(focused.todayPicks.first?.scoreBreakdown)
        XCTAssertEqual(focusedFirstBreakdown.interestMax, 46.0)
        XCTAssertFalse(focusedFirstBreakdown.highlights.isEmpty)

        let discoveryPicks = discovery.todayPicks.filter { $0.scoreBreakdown?.isDiscoveryPick == true }
        XCTAssertEqual(discoveryPicks.count, 2)
        for item in discoveryPicks {
            XCTAssertFalse([188, 36].contains(item.primaryRegionID))
            XCTAssertTrue(item.reasonText.hasPrefix("破圈发现 · "))
            XCTAssertEqual(item.scoreBreakdown?.interestMax, 24.0)
        }
    }

    @MainActor func testPinnedRegionsPrioritizeChartFetchOrderLeadRegionSectionsAndMutuallyExcludeMute() async throws {
        var prefs = DailyPicksUserPreferences.empty
        for rid in [1, 3, 4, 36, 188] {
            prefs.togglePinRegion(rid)
        }
        // Capped at maxPinnedRegions (4), retaining most recent 4
        XCTAssertEqual(prefs.pinnedRegionIDs, [3, 4, 36, 188])

        let profile = DailyPicksProfileBuilder.build(from: [], now: Self.fixedNow)
        let chartIDs = profile.topRankingRegionIDs(limit: 4, pinnedRegionIDs: [211, 3])
        XCTAssertEqual(Array(chartIDs.prefix(2)), [211, 3])

        let suiteName = "cc.bili.tests.dailyPicks.pins.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DailyPicksPinTests-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: suiteName))
        let diskStore = DailyPicksDiskStore(directoryURL: tempDir)
        let mockAPI = MockDailyPicksAPIClient(failWeekly: false)

        let vm = DailyPicksViewModel(
            api: mockAPI, libraryStore: libraryStore, sessionStore: sessionStore, diskStore: diskStore,
            nowProvider: { Self.fixedNow })
        await vm.loadIfNeeded()

        // Mute 影视 (181), then pin 影视 (181) -> pinning clears mute and lifts 影视 to the first section
        vm.toggleRegionPenalty(regionID: 181, title: "影视")
        XCTAssertTrue(vm.negativeFeedback.isRegionPenalized(181))
        vm.togglePinRegion(regionID: 181, title: "影视")
        XCTAssertTrue(vm.userPreferences.isRegionPinned(181))
        XCTAssertFalse(vm.negativeFeedback.isRegionPenalized(181))
        XCTAssertEqual(vm.snapshot?.regionSections.first?.regionID, 181)
        XCTAssertEqual(vm.snapshot?.regionSections.first?.isPinned, true)

        // Switching recommendation style persists to LibraryStore and rescores in-place without changing batchIndex
        let prevBatch = vm.snapshot?.batchIndex
        vm.updateRecommendationStyle(.discovery)
        XCTAssertEqual(libraryStore.dailyPicksRecommendationStyle, .discovery)
        XCTAssertEqual(vm.snapshot?.batchIndex, prevBatch)

        // Muting a pinned region unpins it automatically
        vm.toggleRegionPenalty(regionID: 181, title: "影视")
        XCTAssertFalse(vm.userPreferences.isRegionPinned(181))
        XCTAssertTrue(vm.negativeFeedback.isRegionPenalized(181))
    }

    @MainActor func testWatchedStateTrackingDismissWatchedBackfillsInPlaceAndExplainActionResolvesScoredVideo() async throws {
        let suiteName = "cc.bili.tests.dailyPicks.watched.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DailyPicksWatchedTests-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: suiteName))
        let diskStore = DailyPicksDiskStore(directoryURL: tempDir)
        let mockAPI = MockDailyPicksAPIClient(failWeekly: false)

        let vm = DailyPicksViewModel(
            api: mockAPI, libraryStore: libraryStore, sessionStore: sessionStore, diskStore: diskStore,
            nowProvider: { Self.fixedNow })
        await vm.loadIfNeeded()

        let initial = try XCTUnwrap(vm.snapshot)
        let firstPick = try XCTUnwrap(initial.todayPicks.first)
        XCTAssertEqual(vm.watchedDisplayedCount, 0)

        // Explain action resolves the matching DailyPicksScoredVideo with populated scoreBreakdown
        vm.explainRecommendation(for: firstPick.videoItem)
        XCTAssertEqual(vm.explainingVideo?.video.bvid, firstPick.video.bvid)
        XCTAssertNotNil(vm.explainingVideo?.scoreBreakdown)

        // Marking opened & recording session watch updates watchedDisplayedCount without abruptly removing the card
        vm.markVideoOpened(firstPick.videoItem)
        libraryStore.recordSessionWatchedVideo(bvid: firstPick.video.bvid)
        vm.syncLocalWatchedState()
        XCTAssertEqual(vm.watchedDisplayedCount, 1)
        XCTAssertTrue(vm.snapshot?.allDisplayedVideos.contains(where: { $0.video.bvid == firstPick.video.bvid }) == true)

        // Explicit dismiss replaces watched video in-place while keeping batchIndex unchanged
        vm.dismissWatchedDisplayedVideos()
        XCTAssertEqual(vm.snapshot?.batchIndex, initial.batchIndex)
        XCTAssertFalse(vm.snapshot?.allDisplayedVideos.contains(where: { $0.video.bvid == firstPick.video.bvid }) == true)
        XCTAssertEqual(vm.watchedDisplayedCount, 0)
    }

    @MainActor func testWeeklyReportShareSummaryTextAndBackupArchiveV2PreservesPinnedRegionsAndSettingsBackup() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let anchorNow = try XCTUnwrap(utc.date(from: DateComponents(year: 2025, month: 12, day: 17, hour: 12)))
        let prevWeek = DailyPicksWeekInterval.previousCompleteWeek(relativeTo: anchorNow, calendar: utc)

        let report = try XCTUnwrap(
            DailyPicksWeeklyReportBuilder.buildReport(
                for: prevWeek,
                signals: [
                    DailyPicksSignalEntry(
                        bvid: "BV1secretBVID", aid: 1, title: "深度评测", ownerMID: 1001, ownerName: "评测君",
                        tid: 188, tname: "科技", duration: 600,
                        timestamp: prevWeek.startDate.addingTimeInterval(3600 * 12),
                        completionRatio: 0.90, kind: .history, tags: ["SwiftUI"])
                ],
                previousReport: nil,
                accountMID: 88,
                isInProgressPreview: false,
                calendar: utc,
                now: anchorNow))

        let shareText = report.shareSummaryText()
        XCTAssertTrue(shareText.contains(prevWeek.weekKey))
        XCTAssertTrue(shareText.contains("科技"))
        XCTAssertTrue(shareText.contains("SwiftUI"))
        XCTAssertFalse(shareText.contains("BV1secretBVID"))

        // Backup v2 preserves pinned regions cleanly
        let dirA = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DailyPicksV2A-\(UUID().uuidString)", isDirectory: true)
        let dirB = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DailyPicksV2B-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }
        let storeA = DailyPicksDiskStore(directoryURL: dirA)
        storeA.saveUserPreferences(DailyPicksUserPreferences(pinnedRegionIDs: [188, 211]))
        let data = try storeA.exportBackupArchive(appVersion: "2.2.1", now: anchorNow).encodeJSONData()
        let decoded = try DailyPicksBackupArchive.decodeJSONData(data)
        XCTAssertEqual(decoded.formatVersion, 2)
        let storeB = DailyPicksDiskStore(directoryURL: dirB)
        _ = storeB.importBackupArchive(decoded, now: anchorNow)
        XCTAssertEqual(storeB.loadUserPreferences().pinnedRegionIDs, [188, 211])

        // Full-app SettingsBackupService automatically exports & restores Daily Picks UserDefaults settings
        let suiteA = "cc.bili.tests.dp.settingsA.\(UUID().uuidString)"
        let suiteB = "cc.bili.tests.dp.settingsB.\(UUID().uuidString)"
        let defaultsA = UserDefaults(suiteName: suiteA)!
        let defaultsB = UserDefaults(suiteName: suiteB)!
        defaultsA.removePersistentDomain(forName: suiteA)
        defaultsB.removePersistentDomain(forName: suiteB)
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }
        let libA = LibraryStore(userDefaults: defaultsA)
        libA.setDailyPicksPerRegionCount(4)
        libA.setDailyPicksRecommendationStyle(.discovery)
        let settingsArchive = SettingsBackupService.exportArchive(from: defaultsA)
        _ = try SettingsBackupService.importArchive(settingsArchive, into: defaultsB)
        let libB = LibraryStore(userDefaults: defaultsB)
        XCTAssertEqual(libB.dailyPicksPerRegionCount, 4)
        XCTAssertEqual(libB.dailyPicksRecommendationStyle, .discovery)
    }

    func testFollowingFeedCandidatesInferOwnerPrimaryRegionAndDualDistinctRegionRelatedSeeds() async throws {
        let now = Self.fixedNow
        let followingCandidate = DailyPicksCandidate(
            video: DailyPicksStoredVideo(
                video: VideoItem(
                    bvid: "BV1followNew1", aid: 7701, title: "刚刚发布的高质量架构深潜", pic: nil, desc: nil,
                    duration: 620, pubdate: Int(now.timeIntervalSince1970) - 3600 * 4,
                    owner: VideoOwner(mid: 8188, name: "科技导师", face: nil),
                    stat: VideoStat(view: 22_000, danmaku: 180, reply: 120, like: 3_200, coin: 1_500, favorite: 2_100),
                    cid: 1, pages: nil, dimension: nil)),
            tid: nil, tname: nil, sources: [.followingFeed], rankPosition: nil, weeklyIssueTitle: nil)

        // Two high-completion history signals in distinct primary regions (科技 188 & 知识 36)
        let extraHistory = [
            DailyPicksSignalEntry(
                bvid: "BV1seedKnow", aid: 78, title: "宏观历史深析",
                ownerMID: 9036, ownerName: "知识导师", tid: 36, tname: "知识", duration: 700,
                timestamp: now.addingTimeInterval(-3600 * 18), completionRatio: 0.90, kind: .history)
        ]

        let mockAPI = MockDailyPicksAPIClient(
            failWeekly: false, includeSignedInSignals: true, extraHistorySignals: extraHistory,
            followingVideoCandidates: [followingCandidate])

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
            now: now)

        let relatedCount = await mockAPI.relatedFetchCount
        let followingCount = await mockAPI.followingVideoFetchCount
        XCTAssertEqual(relatedCount, 2)
        XCTAssertEqual(followingCount, 1)

        let matched = try XCTUnwrap(result.snapshot.todayPicks.first(where: { $0.video.bvid == "BV1followNew1" }))
        // Inferred UP 8188's dominant primary region (科技 188) even though followingFeed omitted tid/tname
        XCTAssertEqual(matched.primaryRegionID, 188)
        XCTAssertEqual(matched.reasonText, "关注新作")
        XCTAssertTrue(matched.scoreBreakdown?.highlights.contains(where: { $0.contains("最新投稿") }) == true)
    }

    @MainActor func testBoostedKeywordsApplyPositiveBoostMutuallyExcludeMuteAndRoundTripBackup() async throws {
        var prefs = DailyPicksUserPreferences.empty
        for idx in 1...10 {
            _ = prefs.addBoostedKeyword("主题\(idx)")
        }
        XCTAssertEqual(prefs.boostedKeywords.count, DailyPicksUserPreferences.maxBoostedKeywords)

        let now = Self.fixedNow
        let boostedCandidate = Self.makeCandidate(
            bvid: "BV1kwHit", tid: 188, ownerMID: 601, views: 80_000, fav: 3_000, sources: [.popular])
        let titledCandidate = DailyPicksCandidate(
            video: DailyPicksStoredVideo(
                video: VideoItem(
                    bvid: "BV1kwHit", aid: 6010, title: "SwiftUI 并发架构进阶指南", pic: nil, desc: nil,
                    duration: 540, pubdate: Int(now.timeIntervalSince1970) - 3600 * 12,
                    owner: VideoOwner(mid: 601, name: "架构师", face: nil),
                    stat: VideoStat(view: 80_000, danmaku: 100, reply: 80, like: 4_000, coin: 1_500, favorite: 3_000),
                    cid: 1, pages: nil, dimension: nil)),
            tid: 188, tname: "科技", sources: [.popular], rankPosition: nil, weeklyIssueTitle: nil)
        let plainCandidate = boostedCandidate

        let withoutBoost = DailyPicksScoringEngine.generateSnapshot(
            dayKey: "2025-12-15", accountMID: nil, isSignedIn: false,
            candidates: [titledCandidate], profile: .empty, userPreferences: .empty,
            configuration: DailyPicksScoringConfiguration(todayPickCount: 1, growthPickCount: 0), now: now)
        let withBoost = DailyPicksScoringEngine.generateSnapshot(
            dayKey: "2025-12-15", accountMID: nil, isSignedIn: false,
            candidates: [titledCandidate, plainCandidate], profile: .empty,
            userPreferences: DailyPicksUserPreferences(boostedKeywords: ["SwiftUI"]),
            configuration: DailyPicksScoringConfiguration(todayPickCount: 1, growthPickCount: 0), now: now)

        let boostedItem = try XCTUnwrap(withBoost.todayPicks.first)
        XCTAssertEqual(boostedItem.reasonText, "关注主题 · SwiftUI")
        XCTAssertGreaterThan(boostedItem.score, (withoutBoost.todayPicks.first?.score ?? 0) + 5.0)
        XCTAssertTrue(boostedItem.scoreBreakdown?.highlights.contains(where: { $0.contains("SwiftUI") }) == true)

        // Verify ViewModel mutual exclusion with tag mute and backup archive round-trip
        let suiteName = "cc.bili.tests.dp.kw.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let dirA = FileManager.default.temporaryDirectory.appendingPathComponent("DPKwA-\(UUID().uuidString)", isDirectory: true)
        let dirB = FileManager.default.temporaryDirectory.appendingPathComponent("DPKwB-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }
        let vm = DailyPicksViewModel(
            api: MockDailyPicksAPIClient(failWeekly: false), libraryStore: LibraryStore(userDefaults: defaults),
            sessionStore: SessionStore(keychain: KeychainStore.inMemory(service: suiteName)),
            diskStore: DailyPicksDiskStore(directoryURL: dirA), nowProvider: { now })
        await vm.loadIfNeeded()

        vm.toggleTagMute("SwiftUI")
        XCTAssertTrue(vm.negativeFeedback.isTagMuted("SwiftUI"))
        XCTAssertTrue(vm.addBoostedKeyword("SwiftUI"))
        XCTAssertTrue(vm.userPreferences.isKeywordBoosted("SwiftUI"))
        XCTAssertFalse(vm.negativeFeedback.isTagMuted("SwiftUI"))

        let jsonData = try vm.exportBackupJSONData()
        let storeB = DailyPicksDiskStore(directoryURL: dirB)
        _ = storeB.importBackupArchive(try DailyPicksBackupArchive.decodeJSONData(jsonData), now: now)
        XCTAssertEqual(storeB.loadUserPreferences().boostedKeywords, ["SwiftUI"])

        vm.toggleTagMute("SwiftUI")
        XCTAssertFalse(vm.userPreferences.isKeywordBoosted("SwiftUI"))
    }

    @MainActor func testExternalLibraryStoreSettingsUpdatesAutomaticallyRescoreDailyPicksViewModel() async throws {
        let suiteName = "cc.bili.tests.dp.extSync.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DailyPicksExtSync-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: suiteName))
        let diskStore = DailyPicksDiskStore(directoryURL: tempDir)
        let vm = DailyPicksViewModel(
            api: MockDailyPicksAPIClient(failWeekly: false), libraryStore: libraryStore,
            sessionStore: sessionStore, diskStore: diskStore, nowProvider: { Self.fixedNow })
        await vm.loadIfNeeded()
        XCTAssertEqual(vm.snapshot?.regionSections.first?.items.count, 3)

        // Simulate changing Daily Picks settings externally from MineSettingsViews
        libraryStore.setDailyPicksPerRegionCount(4)
        libraryStore.setDailyPicksRecommendationStyle(.focused)
        try await Task.sleep(nanoseconds: 80_000_000)

        XCTAssertEqual(vm.snapshot?.regionSections.first?.items.count, 4)
        XCTAssertEqual(vm.snapshot?.todayPicks.first?.scoreBreakdown?.interestMax, 46.0)
    }

    @MainActor func testDurationFilterPreFiltersCandidatesAndRevertsWhenPoolHasNoMatches() async throws {
        XCTAssertTrue(DailyPicksDurationFilter.short.matches(durationSeconds: 180))
        XCTAssertFalse(DailyPicksDurationFilter.short.matches(durationSeconds: 301))
        XCTAssertTrue(DailyPicksDurationFilter.medium.matches(durationSeconds: 600))
        XCTAssertTrue(DailyPicksDurationFilter.long.matches(durationSeconds: 1_200))
        XCTAssertFalse(DailyPicksDurationFilter.long.matches(durationSeconds: nil))

        let now = Self.fixedNow
        let shortCandidates = (1...4).map { idx in
            DailyPicksCandidate(
                video: DailyPicksStoredVideo(
                    video: VideoItem(
                        bvid: "BV1short_\(idx)", aid: idx, title: "短视频 \(idx)", pic: nil, desc: nil,
                        duration: 150, pubdate: Int(now.timeIntervalSince1970) - 3600,
                        owner: VideoOwner(mid: 100 + idx, name: "UP\(idx)", face: nil),
                        stat: VideoStat(view: 50_000, danmaku: 50, reply: 30, like: 3_000, coin: 800, favorite: 1_200),
                        cid: 1, pages: nil, dimension: nil)),
                tid: 188, tname: "科技", sources: [.popular], rankPosition: nil, weeklyIssueTitle: nil)
        }
        let longCandidates = (1...4).map { idx in
            DailyPicksCandidate(
                video: DailyPicksStoredVideo(
                    video: VideoItem(
                        bvid: "BV1long_\(idx)", aid: 100 + idx, title: "深度长视频 \(idx)", pic: nil, desc: nil,
                        duration: 1_800, pubdate: Int(now.timeIntervalSince1970) - 3600,
                        owner: VideoOwner(mid: 200 + idx, name: "长UP\(idx)", face: nil),
                        stat: VideoStat(view: 90_000, danmaku: 90, reply: 60, like: 5_000, coin: 2_000, favorite: 4_000),
                        cid: 1, pages: nil, dimension: nil)),
                tid: 36, tname: "知识", sources: [.popular], rankPosition: nil, weeklyIssueTitle: nil)
        }

        let shortSnap = DailyPicksScoringEngine.generateSnapshot(
            dayKey: "2025-12-15", accountMID: nil, isSignedIn: false,
            candidates: shortCandidates + longCandidates, profile: .empty,
            configuration: DailyPicksScoringConfiguration(todayPickCount: 4, growthPickCount: 0, durationFilter: .short),
            now: now)
        XCTAssertEqual(shortSnap.todayPicks.count, 4)
        XCTAssertTrue(shortSnap.allDisplayedVideos.allSatisfy { ($0.video.duration ?? 0) <= 300 })

        // In ViewModel: mock pool videos are 420–500s -> `.long` has no match and safely reverts to `.all`
        let suiteName = "cc.bili.tests.dp.dur.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("DPDur-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        let vm = DailyPicksViewModel(
            api: MockDailyPicksAPIClient(failWeekly: false), libraryStore: LibraryStore(userDefaults: defaults),
            sessionStore: SessionStore(keychain: KeychainStore.inMemory(service: suiteName)),
            diskStore: DailyPicksDiskStore(directoryURL: tempDir), nowProvider: { now })
        await vm.loadIfNeeded()
        vm.updateDurationFilter(.long)
        XCTAssertEqual(vm.durationFilter, .all)
        vm.updateDurationFilter(.medium)
        XCTAssertEqual(vm.durationFilter, .medium)
        XCTAssertFalse(vm.snapshot?.todayPicks.isEmpty ?? true)
    }

    @MainActor func testDailyArchiveRetainsMax7DaysPerAccountAndSupportsSwitchingBackToToday() async throws {
        let suiteName = "cc.bili.tests.dp.archive7.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("DPArch7-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let store = DailyPicksDiskStore(directoryURL: tempDir)
        // Save 9 distinct days for guest (nil, false) -> only newest 7 are retained
        for day in 7...15 {
            let dayKey = String(format: "2025-12-%02d", day)
            let snap = DailyPicksSnapshot(
                dayKey: dayKey, generatedAt: Self.fixedNow.addingTimeInterval(TimeInterval((day - 15) * 86_400)),
                batchIndex: 1, isSignedIn: false, accountMID: nil,
                profileSummary: DailyPicksProfileSummary(
                    historySampleCount: 0, favoriteCount: 0, watchLaterCount: 0, followingCount: 0,
                    topRegionTitles: [], preferredDurationSeconds: nil),
                todayPicks: [
                    DailyPicksScoredVideo(
                        video: Self.makeCandidate(bvid: "BV1day\(day)", tid: 188, ownerMID: 1, views: 1000, fav: 50, sources: [.popular]).video,
                        primaryRegionID: 188, primaryRegionTitle: "科技", score: 80, reasonText: "热门", sourceLabels: ["热门"])
                ],
                regionSections: [], degradedSources: [], shownBVIDsToday: ["BV1day\(day)"], hasRemainingCandidates: false)
            store.save(snapshot: snap, poolCache: nil)
        }

        let archives = store.loadArchivedDailySnapshots(accountMID: nil, isSignedIn: false)
        XCTAssertEqual(archives.count, 7)
        XCTAssertEqual(archives.first?.dayKey, "2025-12-15")
        XCTAssertEqual(archives.last?.dayKey, "2025-12-09")

        // Clearing daily cache preserves 7-day archive
        store.clearDailyCachesPreservingFeedback()
        XCTAssertEqual(store.loadArchivedDailySnapshots(accountMID: nil, isSignedIn: false).count, 7)

        let vm = DailyPicksViewModel(
            api: MockDailyPicksAPIClient(failWeekly: false), libraryStore: LibraryStore(userDefaults: defaults),
            sessionStore: SessionStore(keychain: KeychainStore.inMemory(service: suiteName)),
            diskStore: store, nowProvider: { Self.fixedNow })
        await vm.loadIfNeeded()
        XCTAssertTrue(vm.hasPreviousDayArchives)

        vm.selectArchiveDay("2025-12-12")
        XCTAssertTrue(vm.isViewingArchive)
        XCTAssertEqual(vm.displayedSnapshot?.dayKey, "2025-12-12")
        XCTAssertEqual(vm.displayedSnapshot?.todayPicks.first?.video.bvid, "BV1day12")

        vm.selectArchiveDay(nil)
        XCTAssertFalse(vm.isViewingArchive)
        XCTAssertEqual(vm.displayedSnapshot?.dayKey, "2025-12-15")
    }

    @MainActor func testLocalPlaybackCompletionReflowsIntoHistoryAndWeeklyPreviewWhileRespectingIncognitoMode() async throws {
        let suiteName = "cc.bili.tests.dp.reflow.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("DPReflow-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let libraryStore = LibraryStore(userDefaults: defaults)
        let diskStore = DailyPicksDiskStore(directoryURL: tempDir)
        let vm = DailyPicksViewModel(
            api: MockDailyPicksAPIClient(failWeekly: false), libraryStore: libraryStore,
            sessionStore: SessionStore(keychain: KeychainStore.inMemory(service: suiteName)),
            diskStore: diskStore, nowProvider: { Self.fixedNow })
        await vm.loadIfNeeded()

        let pick = try XCTUnwrap(vm.snapshot?.todayPicks.first)
        vm.markVideoOpened(pick.videoItem)
        libraryStore.recordPlaybackProgress(video: pick.videoItem, cid: 1, progress: 336, duration: 420)
        XCTAssertEqual(libraryStore.localCompletionRatio(for: pick.video.bvid) ?? 0, 0.80, accuracy: 0.01)

        vm.syncLocalWatchedState()
        let archivedHistory = diskStore.loadArchivedHistorySignals()
        XCTAssertTrue(archivedHistory.contains(where: { $0.bvid == pick.video.bvid && abs(($0.completionRatio ?? 0) - 0.80) < 0.02 }))
        // Even in guest mode, local watches power current-week preview & local profile!
        XCTAssertNotNil(vm.currentWeekPreviewReport())
        XCTAssertGreaterThanOrEqual(vm.profileSummary(for: .week).historySampleCount, 1)

        // Enabling incognito mode blocks both completion ratio reading and new local signal reflow
        libraryStore.setIncognitoModeEnabled(true)
        XCTAssertNil(libraryStore.localCompletionRatio(for: pick.video.bvid))
        let secondPick = try XCTUnwrap(vm.snapshot?.todayPicks.dropFirst().first)
        vm.markVideoOpened(secondPick.videoItem)
        vm.syncLocalWatchedState()
        XCTAssertFalse(diskStore.loadArchivedHistorySignals().contains(where: { $0.bvid == secondPick.video.bvid }))
    }

    @MainActor func testBatchAddTodayPicksToWatchLaterCallsAPIForEachValidPick() async throws {
        let suiteName = "cc.bili.tests.dp.batchWL.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("DPBatchWL-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let keychain = KeychainStore.inMemory(service: suiteName)
        try keychain.save("mock-sess-88", for: "SESSDATA")
        try keychain.save("DedeUserID=88; SESSDATA=mock-sess-88", for: "LOGIN_COOKIE_HEADER")
        let sessionStore = SessionStore(keychain: keychain)
        let mockAPI = MockDailyPicksAPIClient(failWeekly: false, includeSignedInSignals: true)
        let vm = DailyPicksViewModel(
            api: mockAPI, libraryStore: LibraryStore(userDefaults: defaults), sessionStore: sessionStore,
            diskStore: DailyPicksDiskStore(directoryURL: tempDir), nowProvider: { Self.fixedNow })

        await vm.loadIfNeeded()
        let expectedAIDs = (vm.snapshot?.todayPicks ?? []).compactMap(\.video.aid)
        XCTAssertEqual(expectedAIDs.count, 6)

        await vm.addTodayPicksToWatchLater()
        let added = await mockAPI.watchLaterAddedAIDs
        XCTAssertEqual(added, expectedAIDs)
        XCTAssertEqual(vm.notice?.tone, .success)
    }

    func testGlobalPlaybackReflowThrottlesDuplicateSavesAndRecordsCompletionRatio() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DPGlobalReflow-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = DailyPicksDiskStore(directoryURL: tempDir)
        let video = DailyPicksStoredVideo(
            video: VideoItem(
                bvid: "BV1global01", aid: 5001, title: "AI 编程开发实战分享", pic: nil, desc: nil,
                duration: 600, pubdate: Int(Self.fixedNow.timeIntervalSince1970) - 3600,
                owner: VideoOwner(mid: 7001, name: "全球UP", face: nil),
                stat: nil, cid: 1, pages: nil, dimension: nil))

        // First progress report at 30% (180/600)
        store.recordGlobalPlaybackProgress(
            video: video, progress: 180, duration: 600, accountMID: 88, now: Self.fixedNow)
        let firstEntry = store.loadArchivedHistorySignals().first(where: { $0.bvid == "BV1global01" })
        XCTAssertNotNil(firstEntry)
        XCTAssertEqual(firstEntry?.tid, 188)
        XCTAssertEqual(firstEntry?.completionRatio ?? 0, 0.30, accuracy: 0.01)

        // 5s later with only +0.05 progress jump -> throttled (no overwrite)
        store.recordGlobalPlaybackProgress(
            video: video, progress: 210, duration: 600, accountMID: 88, now: Self.fixedNow.addingTimeInterval(5))
        let afterThrottled = store.loadArchivedHistorySignals().first(where: { $0.bvid == "BV1global01" })
        XCTAssertEqual(afterThrottled?.completionRatio ?? 0, 0.30, accuracy: 0.01)

        // 8s later with +0.50 progress jump -> bypasses throttle and records 0.80 completion
        store.recordGlobalPlaybackProgress(
            video: video, progress: 480, duration: 600, accountMID: 88, now: Self.fixedNow.addingTimeInterval(8))
        let afterJump = store.loadArchivedHistorySignals().first(where: { $0.bvid == "BV1global01" })
        XCTAssertEqual(afterJump?.completionRatio ?? 0, 0.80, accuracy: 0.01)
    }

    @MainActor func testPoolSearchMatchesMultiTermTitleOwnerTagAndRespectsDurationFilter() async throws {
        let now = Self.fixedNow
        let taggedCandidate = DailyPicksCandidate(
            video: DailyPicksStoredVideo(
                video: VideoItem(
                    bvid: "BV1srch1", aid: 1, title: "Xcode 27 性能调优实录", pic: nil, desc: nil,
                    duration: 240, pubdate: Int(now.timeIntervalSince1970) - 3600,
                    owner: VideoOwner(mid: 101, name: "极客阿伟", face: nil),
                    stat: VideoStat(view: 80_000, danmaku: 100, reply: 50, like: 4_000, coin: 1_200, favorite: 2_000),
                    cid: 1, pages: nil, dimension: nil)),
            tid: 188, tname: "科技", sources: [.popular], rankPosition: nil, weeklyIssueTitle: nil,
            tags: ["SwiftUI", "性能分析"])
        let otherCandidate = Self.makeCandidate(
            bvid: "BV1srch2", tid: 4, ownerMID: 102, views: 90_000, fav: 3_000, sources: [.popular])

        let hits = DailyPicksScoringEngine.searchPool(
            query: "swiftui 极客阿伟",
            candidates: [taggedCandidate, otherCandidate],
            profile: .empty,
            configuration: DailyPicksScoringConfiguration(durationFilter: .short),
            now: now)
        XCTAssertEqual(hits.map(\.video.bvid), ["BV1srch1"])

        let longFilterHits = DailyPicksScoringEngine.searchPool(
            query: "swiftui",
            candidates: [taggedCandidate, otherCandidate],
            profile: .empty,
            configuration: DailyPicksScoringConfiguration(durationFilter: .long),
            now: now)
        XCTAssertTrue(longFilterHits.isEmpty)

        let suiteName = "cc.bili.tests.dp.search.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("DPSearch-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        let vm = DailyPicksViewModel(
            api: MockDailyPicksAPIClient(failWeekly: false), libraryStore: LibraryStore(userDefaults: defaults),
            sessionStore: SessionStore(keychain: KeychainStore.inMemory(service: suiteName)),
            diskStore: DailyPicksDiskStore(directoryURL: tempDir), nowProvider: { now })
        await vm.loadIfNeeded()
        vm.togglePoolSearch()
        XCTAssertTrue(vm.isPoolSearchPresented)
        vm.poolSearchQuery = "热门精选"
        XCTAssertTrue(vm.isPoolSearchActive)
        XCTAssertFalse(vm.poolSearchResults.isEmpty)
        vm.togglePoolSearch()
        XCTAssertFalse(vm.isPoolSearchPresented)
        XCTAssertEqual(vm.poolSearchQuery, "")
    }

    @MainActor func testPortraitFeedSourcePrioritizesUnwatchedVideosAndBuildsSwipeRoute() async throws {
        let suiteName = "cc.bili.tests.dp.binge.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("DPBinge-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        let vm = DailyPicksViewModel(
            api: MockDailyPicksAPIClient(failWeekly: false), libraryStore: LibraryStore(userDefaults: defaults),
            sessionStore: SessionStore(keychain: KeychainStore.inMemory(service: suiteName)),
            diskStore: DailyPicksDiskStore(directoryURL: tempDir), nowProvider: { Self.fixedNow })
        await vm.loadIfNeeded()

        let firstPick = try XCTUnwrap(vm.snapshot?.todayPicks.first)
        vm.markVideoOpened(firstPick.videoItem)

        let queue = vm.portraitFeedVideos
        XCTAssertGreaterThanOrEqual(queue.count, 6)
        // Watched video is moved behind unwatched videos so binge-swipe starts fresh
        XCTAssertNotEqual(queue.first?.bvid, firstPick.video.bvid)
        XCTAssertEqual(queue.last?.bvid, firstPick.video.bvid)

        let route = try XCTUnwrap(vm.makePortraitFeedRoute())
        XCTAssertEqual(route.startVideo.bvid, queue.first?.bvid)
        XCTAssertTrue(route.session.allowsVerticalPaging)
        XCTAssertFalse(route.session.verticalOnlyFilter)
        XCTAssertGreaterThanOrEqual(route.session.items.count, 6)
    }

    @MainActor func testRetiredDailyPicksReminderPreferencesAreRemovedAndSearchCatalogExcludesReminderKeywords() {
        let suiteName = "cc.bili.tests.dp.retiredReminder.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: "cc.bili.dailyPicks.reminderEnabled.v1")
        defaults.set(9, forKey: "cc.bili.dailyPicks.reminderHour.v1")
        defaults.set(30, forKey: "cc.bili.dailyPicks.reminderMinute.v1")
        defaults.set(DailyPicksRecommendationStyle.discovery.rawValue, forKey: "cc.bili.dailyPicks.recommendationStyle.v1")
        defaults.set("preserved", forKey: "unrelated.user.data")

        let libraryStore = LibraryStore(userDefaults: defaults)
        XCTAssertNil(defaults.object(forKey: "cc.bili.dailyPicks.reminderEnabled.v1"))
        XCTAssertNil(defaults.object(forKey: "cc.bili.dailyPicks.reminderHour.v1"))
        XCTAssertNil(defaults.object(forKey: "cc.bili.dailyPicks.reminderMinute.v1"))
        XCTAssertEqual(libraryStore.dailyPicksRecommendationStyle, .discovery)
        XCTAssertEqual(defaults.string(forKey: "unrelated.user.data"), "preserved")

        XCTAssertFalse(MineSearchCatalog.search("定时提醒").contains(where: { $0.route == .homeAndSearchSettings }))
        XCTAssertTrue(MineSearchCatalog.search("破圈探索").contains(where: { $0.route == .homeAndSearchSettings }))
    }

    func testPresentationPolicyAlignsPlayerGearIconSurfaceSeparationAndHumanCopy() {
        XCTAssertEqual(DailyPicksPresentationPolicy.settingsToolbarSymbolName, "gear")
        XCTAssertEqual(DailyPicksPresentationPolicy.settingsToolbarAccessibilityLabel, "每日必看设置")
        XCTAssertTrue(DailyPicksPresentationPolicy.showsTopBarAvatarAlongsideSettings)
        XCTAssertTrue(DailyPicksPresentationPolicy.usesPullRefreshToRotateBatch)
        XCTAssertGreaterThanOrEqual(DailyPicksPresentationPolicy.minimumTapTargetHeight, 44)
        XCTAssertFalse(DailyPicksPresentationPolicy.usesGroupedCardSurface(for: .singleColumn))
        XCTAssertFalse(DailyPicksPresentationPolicy.usesGroupedCardSurface(for: .doubleColumn))
        XCTAssertTrue(DailyPicksPresentationPolicy.usesGroupedCardSurface(for: .borderedSingleColumn))
        XCTAssertTrue(DailyPicksPresentationPolicy.usesGroupedCardSurface(for: .borderedDoubleColumn))

        let signedInSnapshot = DailyPicksSnapshot(
            dayKey: "2026-12-16", generatedAt: Self.fixedNow, batchIndex: 1, isSignedIn: true, accountMID: 42,
            profileSummary: DailyPicksProfileSummary(
                historySampleCount: 80, favoriteCount: 30, watchLaterCount: 10, followingCount: 8,
                topRegionTitles: ["科技", "知识"], preferredDurationSeconds: 600),
            todayPicks: [], regionSections: [], degradedSources: [], shownBVIDsToday: [],
            hasRemainingCandidates: true)
        let subtitle = DailyPicksPresentationPolicy.mastheadSubtitle(
            snapshot: signedInSnapshot, isViewingArchive: false)
        XCTAssertEqual(subtitle, "常看 科技 · 知识 · 本机 128 条记录")
        XCTAssertFalse(subtitle.contains("偏好信号"))

        let archiveSubtitle = DailyPicksPresentationPolicy.mastheadSubtitle(
            snapshot: signedInSnapshot, isViewingArchive: true)
        XCTAssertTrue(archiveSubtitle.contains("历史清单"))
    }

    @MainActor func testRefreshByRotatingBatchExitsArchiveClearsSearchAndAdvancesBatch() async throws {
        let suiteName = "cc.bili.tests.dp.pullRotate.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DPPullRotate-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: suiteName))
        let diskStore = DailyPicksDiskStore(directoryURL: tempDir)
        let yesterdaySnap = DailyPicksSnapshot(
            dayKey: "2025-12-14", generatedAt: Self.fixedNow.addingTimeInterval(-86_400),
            batchIndex: 1, isSignedIn: false, accountMID: nil,
            profileSummary: DailyPicksProfileSummary(
                historySampleCount: 0, favoriteCount: 0, watchLaterCount: 0, followingCount: 0,
                topRegionTitles: [], preferredDurationSeconds: nil),
            todayPicks: [
                DailyPicksScoredVideo(
                    video: Self.makeCandidate(bvid: "BV1yday", tid: 188, ownerMID: 1, views: 5000, fav: 50, sources: [.popular]).video,
                    primaryRegionID: 188, primaryRegionTitle: "科技", score: 80, reasonText: "热门", sourceLabels: ["热门"])
            ],
            regionSections: [], degradedSources: [], shownBVIDsToday: ["BV1yday"], hasRemainingCandidates: false)
        diskStore.save(snapshot: yesterdaySnap, poolCache: nil)

        let vm = DailyPicksViewModel(
            api: MockDailyPicksAPIClient(failWeekly: false), libraryStore: libraryStore,
            sessionStore: sessionStore, diskStore: diskStore, nowProvider: { Self.fixedNow })
        await vm.loadIfNeeded()
        XCTAssertEqual(vm.snapshot?.batchIndex, 1)
        let batch1BVIDs = Set(vm.snapshot?.allDisplayedVideos.map(\.video.bvid) ?? [])
        XCTAssertFalse(batch1BVIDs.isEmpty)

        // Enter archive view + open pool search, then pull-to-refresh should return to today, close search, and advance to batch 2
        vm.selectArchiveDay("2025-12-14")
        XCTAssertTrue(vm.isViewingArchive)
        vm.togglePoolSearch()
        vm.poolSearchQuery = "科技"
        XCTAssertTrue(vm.isPoolSearchActive)

        await vm.refreshByRotatingBatch()

        XCTAssertFalse(vm.isViewingArchive)
        XCTAssertFalse(vm.isPoolSearchPresented)
        XCTAssertEqual(vm.poolSearchQuery, "")
        XCTAssertEqual(vm.snapshot?.batchIndex, 2)
        let batch2BVIDs = Set(vm.snapshot?.allDisplayedVideos.map(\.video.bvid) ?? [])
        XCTAssertTrue(batch1BVIDs.isDisjoint(with: batch2BVIDs))
    }

    func testDiskStoreInMemoryCacheEliminatesRepeatedDiskDecodesAndCoalescesAsyncWrites() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DPStoreCache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Seed disk with one synchronous store
        let seedStore = DailyPicksDiskStore(directoryURL: tempDir, writesSynchronously: true)
        var seedFeedback = DailyPicksNegativeFeedback.empty
        seedFeedback.recordDislike(bvid: "BV1seed", ownerMID: 11, keywords: ["标题党"])
        seedStore.saveNegativeFeedback(seedFeedback)

        // Open a fresh async store: 20 consecutive reads should decode from disk only once
        let asyncStore = DailyPicksDiskStore(directoryURL: tempDir, writesSynchronously: false)
        for _ in 0..<20 {
            XCTAssertTrue(asyncStore.loadNegativeFeedback().dislikedBVIDSet.contains("BV1seed"))
            _ = asyncStore.loadUserPreferences()
            _ = asyncStore.loadArchivedHistorySignals()
        }
        XCTAssertEqual(asyncStore.diskDecodeCount, 1)

        // Mutate preferences in memory and flush explicitly to verify persistence
        let revBefore = asyncStore.currentRevision
        asyncStore.saveUserPreferences(DailyPicksUserPreferences(pinnedRegionIDs: [188], boostedKeywords: ["SwiftUI"]))
        XCTAssertGreaterThan(asyncStore.currentRevision, revBefore)
        XCTAssertEqual(asyncStore.loadUserPreferences().pinnedRegionIDs, [188])
        asyncStore.flushPendingWrites()

        let verifyStore = DailyPicksDiskStore(directoryURL: tempDir, writesSynchronously: true)
        XCTAssertEqual(verifyStore.loadUserPreferences().boostedKeywords, ["SwiftUI"])
    }

    @MainActor func testViewModelMemoizesProfileSummaryAndWeeklyPreviewAcrossRepeatedReadsAndInvalidatesOnMutation() async throws {
        let suiteName = "cc.bili.tests.dp.memo.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DPMemo-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let keychain = KeychainStore.inMemory(service: suiteName)
        try keychain.save("mock-sess-88", for: "SESSDATA")
        try keychain.save("DedeUserID=88; SESSDATA=mock-sess-88", for: "LOGIN_COOKIE_HEADER")
        let diskStore = DailyPicksDiskStore(directoryURL: tempDir, writesSynchronously: true)
        let vm = DailyPicksViewModel(
            api: MockDailyPicksAPIClient(failWeekly: false, includeSignedInSignals: true),
            libraryStore: LibraryStore(userDefaults: defaults),
            sessionStore: SessionStore(keychain: keychain),
            diskStore: diskStore,
            nowProvider: { Self.fixedNow })
        await vm.loadIfNeeded()

        let tokenBefore = vm.profileDataRevisionToken
        let snap1 = await vm.loadProfileSnapshot(for: .all)
        let snap2 = vm.cachedProfileSnapshot(for: .all)
        XCTAssertEqual(snap1, snap2)

        let reports1 = await vm.loadWeeklyReportsForDisplay()
        let reports2 = vm.allWeeklyReportsForDisplay
        XCTAssertEqual(reports1.map(\.id), reports2.map(\.id))

        // Clearing local data invalidates revision token & cached snapshots cleanly
        vm.clearAllLocalData()
        XCTAssertNotEqual(vm.profileDataRevisionToken, tokenBefore)
        XCTAssertNil(vm.cachedProfileSnapshot(for: .all))
    }

    @MainActor func testViewModelDefersFeedbackRecomputeWhileProfileSheetPresentedAndFlushesOnDismiss() async throws {
        let suiteName = "cc.bili.tests.dp.defer.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DPDefer-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let vm = DailyPicksViewModel(
            api: MockDailyPicksAPIClient(failWeekly: false, includeSignedInSignals: true),
            libraryStore: LibraryStore(userDefaults: defaults),
            sessionStore: SessionStore(keychain: KeychainStore.inMemory(service: suiteName)),
            diskStore: DailyPicksDiskStore(directoryURL: tempDir),
            nowProvider: { Self.fixedNow })
        await vm.loadIfNeeded()

        let initialSnapshot = try XCTUnwrap(vm.snapshot)
        vm.isProfileSheetPresented = true

        // Mutating feedback while profile sheet is open updates local state immediately without churning feed snapshot
        vm.togglePinRegion(regionID: 188, title: "科技")
        XCTAssertTrue(vm.userPreferences.isRegionPinned(188))
        XCTAssertEqual(vm.snapshot, initialSnapshot)
        XCTAssertNil(vm.notice)

        // Closing sheet flushes pending recompute cleanly
        vm.isProfileSheetPresented = false
        vm.flushPendingSheetFeedbackRecompute()
        XCTAssertEqual(vm.snapshot?.regionSections.first?.regionID, 188)
        XCTAssertEqual(vm.snapshot?.regionSections.first?.isPinned, true)
    }

    @MainActor func testAccountSwitchRestoresDiskWithoutPublishingSuspendedPreviousRequest() async throws {
        let suiteName = "cc.bili.tests.dp.accountRace.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DPAccountRace-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let session = SessionStore(keychain: KeychainStore.inMemory(service: suiteName))
        try session.saveLoginCookies(["DedeUserID": "88", "SESSDATA": "session-b"])
        try session.saveLoginCookies(["DedeUserID": "77", "SESSDATA": "session-a"])
        try session.selectMainAccount(mid: 88)
        let library = LibraryStore(userDefaults: defaults)
        let disk = DailyPicksDiskStore(directoryURL: tempDir, writesSynchronously: true)
        let seed = DailyPicksViewModel(
            api: MockDailyPicksAPIClient(failWeekly: false, includeSignedInSignals: true),
            libraryStore: library, sessionStore: session, diskStore: disk, nowProvider: { Self.fixedNow })
        await seed.loadIfNeeded()
        let saved = try XCTUnwrap(seed.snapshot)
        XCTAssertEqual(saved.accountMID, 88)
        try session.selectMainAccount(mid: 77)

        let gate = DailyPicksTestGate()
        let api = MockDailyPicksAPIClient(failWeekly: false, includeSignedInSignals: true, popularGate: gate)
        let vm = DailyPicksViewModel(
            api: api, libraryStore: library, sessionStore: session, diskStore: disk,
            timeouts: DailyPicksPipelineTimeouts(
                signalSourceSeconds: 0, candidateSourceSeconds: 0, tagSampleSeconds: 0),
            nowProvider: { Self.fixedNow })
        let refresh = Task { await vm.forceRefresh() }
        let entered = await gate.waitUntilEntered()
        XCTAssertTrue(entered)
        guard entered else {
            refresh.cancel()
            await gate.release()
            return
        }
        XCTAssertTrue(vm.isLoading)

        try session.selectMainAccount(mid: 88)
        XCTAssertFalse(vm.isLoading)
        XCTAssertFalse(vm.isRefreshing)
        await vm.loadIfNeeded()
        XCTAssertEqual(vm.snapshot, saved)

        await gate.release()
        await refresh.value
        XCTAssertEqual(vm.snapshot, saved)
        XCTAssertEqual(disk.loadSnapshot(forDayKey: saved.dayKey, accountMID: 88, isSignedIn: true), saved)
        let calls = await api.popularFetchCount
        XCTAssertEqual(calls, 1)
    }

    @MainActor func testRefreshUsesFeedbackPreferencesAndSettingsChangedWhileFetching() async throws {
        let suiteName = "cc.bili.tests.dp.feedbackRace.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DPFeedbackRace-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let gate = DailyPicksTestGate()
        let api = MockDailyPicksAPIClient(failWeekly: false, popularGate: gate, gatedPopularFetch: 2)
        let library = LibraryStore(userDefaults: defaults)
        let disk = DailyPicksDiskStore(directoryURL: tempDir, writesSynchronously: true)
        let vm = DailyPicksViewModel(
            api: api, libraryStore: library,
            sessionStore: SessionStore(keychain: KeychainStore.inMemory(service: suiteName)),
            diskStore: disk,
            timeouts: DailyPicksPipelineTimeouts(
                signalSourceSeconds: 0, candidateSourceSeconds: 0, tagSampleSeconds: 0),
            nowProvider: { Self.fixedNow })
        await vm.loadIfNeeded()
        let initial = try XCTUnwrap(vm.snapshot)
        let disliked = try XCTUnwrap(initial.todayPicks.first)
        let blocked = try XCTUnwrap(initial.todayPicks.dropFirst().first?.videoItem.owner)

        let refresh = Task { await vm.forceRefresh() }
        let entered = await gate.waitUntilEntered()
        XCTAssertTrue(entered)
        guard entered else {
            refresh.cancel()
            await gate.release()
            return
        }
        XCTAssertTrue(vm.isRefreshing)
        vm.dislikeVideo(disliked.videoItem)
        vm.blockOwnerLocally(blocked)
        vm.isProfileSheetPresented = true
        vm.togglePinRegion(regionID: 188, title: "科技")
        library.setDailyPicksPerRegionCount(4)
        library.setDailyPicksRecommendationStyle(.focused)

        await gate.release()
        await refresh.value
        let updated = try XCTUnwrap(vm.snapshot)
        XCTAssertFalse(updated.allDisplayedVideos.contains { $0.video.bvid == disliked.video.bvid })
        XCTAssertFalse(updated.allDisplayedVideos.contains { $0.video.ownerMID == blocked.mid })
        XCTAssertEqual(updated.regionSections.first?.regionID, 188)
        XCTAssertEqual(updated.regionSections.first?.isPinned, true)
        XCTAssertEqual(updated.regionSections.first?.items.count, 4)
        XCTAssertEqual(updated.todayPicks.first?.scoreBreakdown?.interestMax, 46.0)
        XCTAssertTrue(disk.loadNegativeFeedback().dislikedBVIDSet.contains(disliked.video.bvid))
        XCTAssertTrue(disk.loadUserPreferences().isRegionPinned(188))
        XCTAssertEqual(disk.loadSnapshot(forDayKey: updated.dayKey, accountMID: nil, isSignedIn: false), updated)
        vm.isProfileSheetPresented = false
        vm.flushPendingSheetFeedbackRecompute()
    }

    func testProfilePersonaDescribesTopRegionsAndPeakHour() {
        let empty = DailyPicksProfileSummary(
            historySampleCount: 0, favoriteCount: 0, watchLaterCount: 0, followingCount: 0,
            topRegionTitles: [], preferredDurationSeconds: nil, insights: .empty)
        XCTAssertEqual(DailyPicksProfilePersona.describe(summary: empty).title, "本机观看画像建立中")

        let insights = DailyPicksProfileInsights(
            topTags: [],
            regionBreakdown: [
                DailyPicksRegionStat(regionID: 188, title: "科技", systemImage: "cpu", share: 0.45, sampleCount: 18),
                DailyPicksRegionStat(regionID: 36, title: "知识", systemImage: "book.closed", share: 0.30, sampleCount: 12),
            ],
            topOwners: [],
            hourlyDistribution: Array(repeating: 0, count: 24),
            peakHourRangeLabel: "22:00 - 23:00",
            averageCompletionRate: 0.78,
            realTagSampledCount: 24)
        let rich = DailyPicksProfileSummary(
            historySampleCount: 30, favoriteCount: 5, watchLaterCount: 2, followingCount: 10,
            topRegionTitles: ["科技", "知识"], preferredDurationSeconds: 840, insights: insights)
        let described = DailyPicksProfilePersona.describe(summary: rich)
        XCTAssertTrue(described.title.contains("深夜"))
        XCTAssertTrue(described.title.contains("科技"))
        XCTAssertTrue(described.subtitle.contains("78%"))
    }

    func testTitleScrollSampleQuantizesAndClampsAboveThreshold() {
        let deepA = DailyPicksTitleScrollSample.quantized(offset: 120, topInset: 59)
        let deepB = DailyPicksTitleScrollSample.quantized(offset: 3_600, topInset: 59)
        XCTAssertEqual(deepA, deepB)
        XCTAssertEqual(deepA.offset, DailyPicksTitleScrollSample.clampThreshold)
        XCTAssertFalse(deepA.isAtTop)

        let topA = DailyPicksTitleScrollSample.quantized(offset: 0.2, topInset: 59.1)
        let topB = DailyPicksTitleScrollSample.quantized(offset: 0.24, topInset: 59.2)
        XCTAssertEqual(topA, topB)
        XCTAssertTrue(topA.isAtTop)

        let midA = DailyPicksTitleScrollSample.quantized(offset: 18.1, topInset: 59)
        let midB = DailyPicksTitleScrollSample.quantized(offset: 18.2, topInset: 59)
        XCTAssertEqual(midA, midB)
        XCTAssertEqual(midA.offset, 18.0)
        XCTAssertFalse(midA.isAtTop)
    }

    func testExtractKeywordsHandlesCJKASCIIPunctuationAndStopWords() {
        let tokens = DailyPicksProfileBuilder.extractKeywords(
            from: "【深度评测】SwiftUI 6.0 / iOS27 性能优化！《超长中文主题分析报告》 2025 - SwiftUI")
        XCTAssertTrue(tokens.contains("深度评测"))
        XCTAssertTrue(tokens.contains("swiftui"))
        XCTAssertTrue(tokens.contains("ios27"))
        XCTAssertTrue(tokens.contains("性能优化"))
        // Long CJK segment (> 6 chars) produces 3-char prefix & suffix
        XCTAssertTrue(tokens.contains("超长中"))
        XCTAssertTrue(tokens.contains("析报告"))
        // Pure digits and duplicates are excluded
        XCTAssertFalse(tokens.contains("2025"))
        XCTAssertEqual(tokens.filter { $0 == "swiftui" }.count, 1)
        XCTAssertLessThanOrEqual(tokens.count, 8)

        let stopOnly = DailyPicksProfileBuilder.extractKeywords(from: "的 了 完整版 官方 视频 12345")
        XCTAssertTrue(stopOnly.isEmpty)
    }

    @MainActor func testDisplayedCellGroupsPrebuildAndDebouncedPoolSearchPopulatesCache() async throws {
        let suiteName = "cc.bili.tests.dp.debouncedSearch.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DPDebouncedSearch-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        let vm = DailyPicksViewModel(
            api: MockDailyPicksAPIClient(failWeekly: false), libraryStore: LibraryStore(userDefaults: defaults),
            sessionStore: SessionStore(keychain: KeychainStore.inMemory(service: suiteName)),
            diskStore: DailyPicksDiskStore(directoryURL: tempDir), nowProvider: { Self.fixedNow })
        await vm.loadIfNeeded()

        let snapshot = try XCTUnwrap(vm.snapshot)
        XCTAssertEqual(vm.displayedCellGroups.todayPicks.count, snapshot.todayPicks.count)
        XCTAssertEqual(vm.displayedCellGroups.growthPicks.count, snapshot.growthPicks.count)
        for section in snapshot.regionSections {
            XCTAssertEqual(vm.displayedCellGroups.regionSectionsByID[section.regionID]?.count, section.items.count)
        }

        vm.togglePoolSearch()
        vm.poolSearchQuery = "热门精选"
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(vm.debouncedPoolSearchResults.isEmpty)
        XCTAssertEqual(vm.debouncedPoolSearchCells.count, vm.debouncedPoolSearchResults.count)
        XCTAssertEqual(vm.poolSearchCells.count, vm.debouncedPoolSearchResults.count)

        vm.poolSearchQuery = ""
        XCTAssertTrue(vm.debouncedPoolSearchResults.isEmpty)
        XCTAssertTrue(vm.poolSearchCells.isEmpty)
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

/// Suspends a fetch until the test explicitly releases it, even if its task is cancelled.
private actor DailyPicksTestGate {
    private var entered = false
    private var released = false
    private var waiters: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var suspended: CheckedContinuation<Void, Never>?

    func suspend() async {
        entered = true
        for waiter in waiters.values { waiter.resume(returning: true) }
        waiters.removeAll()
        guard !released else { return }
        await withCheckedContinuation { suspended = $0 }
    }

    func waitUntilEntered() async -> Bool {
        guard !entered else { return true }
        let id = UUID()
        return await withCheckedContinuation { continuation in
            waiters[id] = continuation
            Task {
                try? await Task.sleep(for: .seconds(10))
                self.waiters.removeValue(forKey: id)?.resume(returning: false)
            }
        }
    }

    func release() {
        released = true
        suspended?.resume()
        suspended = nil
    }
}

private actor MockDailyPicksAPIClient: DailyPicksAPIClientProtocol {
    private(set) var popularFetchCount = 0
    private(set) var historyFetchCount = 0
    private(set) var relatedFetchCount = 0
    private(set) var followingVideoFetchCount = 0
    private(set) var tagFetchCount = 0
    private(set) var watchLaterAddedAIDs: [Int] = []
    let failWeekly: Bool
    let failFavorites: Bool
    let includeSignedInSignals: Bool
    let weeklyDelayNanoseconds: UInt64
    let videoTagsByBVID: [String: [String]]
    let extraHistorySignals: [DailyPicksSignalEntry]
    let followingVideoCandidates: [DailyPicksCandidate]
    let popularGate: DailyPicksTestGate?
    let gatedPopularFetch: Int

    init(
        failWeekly: Bool,
        failFavorites: Bool = false,
        includeSignedInSignals: Bool = false,
        weeklyDelayNanoseconds: UInt64 = 0,
        videoTagsByBVID: [String: [String]] = [:],
        extraHistorySignals: [DailyPicksSignalEntry] = [],
        followingVideoCandidates: [DailyPicksCandidate] = [],
        popularGate: DailyPicksTestGate? = nil,
        gatedPopularFetch: Int = 1
    ) {
        self.failWeekly = failWeekly
        self.failFavorites = failFavorites
        self.includeSignedInSignals = includeSignedInSignals
        self.weeklyDelayNanoseconds = weeklyDelayNanoseconds
        self.videoTagsByBVID = videoTagsByBVID
        self.extraHistorySignals = extraHistorySignals
        self.followingVideoCandidates = followingVideoCandidates
        self.popularGate = popularGate
        self.gatedPopularFetch = gatedPopularFetch
    }

    func fetchDailyPicksHistorySignals(maxPages: Int, pageSize: Int) async throws -> [DailyPicksSignalEntry] {
        historyFetchCount += 1
        guard includeSignedInSignals else { return [] }
        return [
            DailyPicksSignalEntry(
                bvid: "BV1seedHist", aid: 77, title: "Swift 架构设计实战",
                ownerMID: 8188, ownerName: "科技导师", tid: 188, tname: "科技", duration: 600,
                timestamp: Date(timeIntervalSince1970: 1_765_750_000), completionRatio: 0.85, kind: .history)
        ] + extraHistorySignals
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
        if popularFetchCount == gatedPopularFetch, let popularGate {
            await popularGate.suspend()
        }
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
    func fetchDailyPicksFollowingVideoCandidates(limit: Int) async throws -> [DailyPicksCandidate] {
        followingVideoFetchCount += 1
        return followingVideoCandidates
    }
    func fetchDailyPicksVideoTags(aid: Int?, bvid: String?) async throws -> [String] {
        tagFetchCount += 1
        if let bvid, let tags = videoTagsByBVID[bvid] {
            return tags
        }
        return []
    }
    func addDailyPickToWatchLater(aid: Int) async throws {
        watchLaterAddedAIDs.append(aid)
    }
}
