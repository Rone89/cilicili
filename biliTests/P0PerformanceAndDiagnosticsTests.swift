import Combine
import Foundation
import SwiftUI
import UIKit
import XCTest
import os

@testable import bili

private nonisolated final class RetiredKeyTrackingUserDefaults: UserDefaults, @unchecked Sendable {
    private struct State: Sendable {
        var trackedKeys = Set<String>()
        var retiredReadCount = 0
        var retiredRemoveCount = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func setTrackedKeys(_ keys: Set<String>) {
        state.withLock {
            $0.trackedKeys = keys
            $0.retiredReadCount = 0
            $0.retiredRemoveCount = 0
        }
    }

    func resetCounters() {
        state.withLock {
            $0.retiredReadCount = 0
            $0.retiredRemoveCount = 0
        }
    }

    var retiredReadCount: Int { state.withLock { $0.retiredReadCount } }
    var retiredRemoveCount: Int { state.withLock { $0.retiredRemoveCount } }

    override func object(forKey defaultName: String) -> Any? {
        state.withLock {
            if $0.trackedKeys.contains(defaultName) {
                $0.retiredReadCount += 1
            }
        }
        return super.object(forKey: defaultName)
    }

    override func removeObject(forKey defaultName: String) {
        state.withLock {
            if $0.trackedKeys.contains(defaultName) {
                $0.retiredRemoveCount += 1
            }
        }
        super.removeObject(forKey: defaultName)
    }
}

private final class MockP0SearchAPI: SearchAPIProviding, @unchecked Sendable {
    struct State {
        var requestedPages: [Int] = []
        var failPage2 = false
        var page2DelayNanoseconds: UInt64 = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func configure(failPage2: Bool = false, page2DelayNanoseconds: UInt64 = 0) {
        state.withLock {
            $0.failPage2 = failPage2
            $0.page2DelayNanoseconds = page2DelayNanoseconds
        }
    }

    var requestedPages: [Int] { state.withLock { $0.requestedPages } }

    func fetchHotSearch() async throws -> [HotSearchItem] { [] }
    func fetchSearchSuggest(term: String) async throws -> [SearchSuggestItem] { [] }
    func searchLiveRooms(keyword: String, page: Int) async throws -> [SearchLiveRoomItem] { [] }
    func searchUsers(keyword: String, page: Int) async throws -> [SearchUserItem] { [] }
    func searchBangumi(keyword: String, page: Int) async throws -> [SearchMediaItem] { [] }
    func searchMovies(keyword: String, page: Int) async throws -> [SearchMediaItem] { [] }
    func searchArticles(keyword: String, page: Int) async throws -> [SearchArticleItem] { [] }

    func searchVideos(keyword: String, page: Int, order: String?) async throws -> [VideoItem] {
        let config = state.withLock { s -> (Bool, UInt64) in
            s.requestedPages.append(page)
            return (s.failPage2, s.page2DelayNanoseconds)
        }
        if page == 2, config.1 > 0 {
            try await Task.sleep(nanoseconds: config.1)
        }
        try Task.checkCancellation()
        if page == 2, config.0 {
            throw URLError(.timedOut)
        }
        return (1...5).map { idx in
            VideoItem(
                bvid: "BV1p0\(keyword)\(page)x\(idx)",
                aid: page * 100 + idx,
                title: "\(keyword)-p\(page)-\(idx)",
                pic: "https://i0.hdslb.com/bfs/archive/test.jpg",
                desc: nil,
                duration: 120,
                pubdate: nil,
                owner: nil,
                stat: nil,
                cid: nil,
                pages: nil,
                dimension: nil,
                recommendReason: nil
            )
        }
    }
}

final class P0PerformanceAndDiagnosticsTests: XCTestCase {
    // MARK: - P0-1: Image 16pt Request Size Quantization

    func testRemoteImageSizeQuantizerBoundaries() {
        XCTAssertEqual(RemoteImageSizeQuantizer.quantizedPoints(1), 16)
        XCTAssertEqual(RemoteImageSizeQuantizer.quantizedPoints(16), 16)
        XCTAssertEqual(RemoteImageSizeQuantizer.quantizedPoints(17), 32)
        XCTAssertEqual(RemoteImageSizeQuantizer.quantizedPoints(140), 144)
        XCTAssertEqual(RemoteImageSizeQuantizer.quantizedPoints(172), 176)
        XCTAssertEqual(RemoteImageSizeQuantizer.quantizedPoints(176), 176)
        XCTAssertEqual(RemoteImageSizeQuantizer.quantizedPoints(177), 192)
    }

    @MainActor func testNearbyFittingSizesProduceIdenticalURLsTargetPixelsAndPrefetchIdentity() {
        let source = "https://i0.hdslb.com/bfs/archive/sample.jpg"
        let sizeA = CGSize(width: 172, height: 97)
        let sizeB = CGSize(width: 176, height: 99)

        XCTAssertEqual(
            source.biliCoverThumbnailURL(fitting: sizeA, scale: 3),
            source.biliCoverThumbnailURL(fitting: sizeB, scale: 3)
        )
        XCTAssertEqual(
            source.biliImageThumbnailURL(fitting: sizeA, scale: 3),
            source.biliImageThumbnailURL(fitting: sizeB, scale: 3)
        )
        XCTAssertEqual(
            String.biliThumbnailMaxPixelSide(fitting: sizeA, scale: 3),
            String.biliThumbnailMaxPixelSide(fitting: sizeB, scale: 3)
        )

        let metricsA = HomeFeedLayoutMetrics(mode: .doubleColumn, containerWidth: 374, coverAspectRatio: .sixteenByNine)
        let metricsB = HomeFeedLayoutMetrics(mode: .doubleColumn, containerWidth: 382, coverAspectRatio: .sixteenByNine)
        let profileA = HomeFeedCoverPrefetchProfile.make(layout: .doubleColumn, metrics: metricsA, displayScale: 3)
        let profileB = HomeFeedCoverPrefetchProfile.make(layout: .doubleColumn, metrics: metricsB, displayScale: 3)
        XCTAssertEqual(profileA.cacheIdentity, profileB.cacheIdentity)
        XCTAssertEqual(profileA.targetPixelSize, profileB.targetPixelSize)
    }

    func testExplicitPixelThumbnailBuildersRemainExact() {
        let source = "https://i0.hdslb.com/bfs/archive/sample.jpg"
        XCTAssertTrue(source.biliCoverThumbnailURL(width: 480, height: 270).contains("@480w_270h"))
        XCTAssertTrue(source.biliImageThumbnailURL(maxSide: 480).contains("@480w"))
    }

    // MARK: - P0-2: FeedLoadAdmission State Machine & SearchViewModel Integration

    func testFeedLoadAdmissionDeduplicatesInFlightAndCompletedCursorsAndAllowsRetryAfterFailure() throws {
        var admission = FeedLoadAdmission()
        let first = try XCTUnwrap(admission.admit(.loadMore(cursor: "page:2")))
        XCTAssertTrue(admission.hasInFlightLoads)
        XCTAssertTrue(admission.isInFlight(.loadMore(cursor: "page:2")))

        // Duplicate while in-flight is rejected.
        XCTAssertNil(admission.admit(.loadMore(cursor: "page:2")))
        XCTAssertEqual(admission.duplicateSuppressionCount, 1)

        // Failed finish does NOT mark cursor as completed -> retry allowed.
        admission.finish(first, succeeded: false)
        XCTAssertFalse(admission.hasInFlightLoads)
        let retry = try XCTUnwrap(admission.admit(.loadMore(cursor: "page:2")))

        // Successful finish marks cursor completed -> duplicate suppressed in same generation.
        admission.finish(retry, succeeded: true)
        XCTAssertNil(admission.admit(.loadMore(cursor: "page:2")))
        XCTAssertEqual(admission.duplicateSuppressionCount, 2)

        // Superseding advances generation, invalidates old tokens, and clears completed cursors.
        let refreshToken = admission.supersedeAndAdmit(.refresh)
        XCTAssertEqual(refreshToken.generation, 1)
        XCTAssertFalse(admission.isCurrent(retry))
        XCTAssertTrue(admission.isCurrent(refreshToken))

        // Finishing a stale token must NOT affect the active generation.
        admission.finish(retry, succeeded: true)
        XCTAssertTrue(admission.isInFlight(.refresh))

        admission.finish(refreshToken, succeeded: true)
        XCTAssertNotNil(admission.admit(.loadMore(cursor: "page:2")))
    }

    @MainActor func testSearchViewModelLoadMoreRetriesOnFailureAndSupersedesOnNewSearch() async {
        let suiteName = "P0SearchTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let api = MockP0SearchAPI()
        let vm = SearchViewModel(api: api, historyDefaults: defaults)
        await vm.search("swift")
        XCTAssertEqual(vm.results.count, 5)
        XCTAssertEqual(api.requestedPages, [1])

        // Simulate failure on page 2 -> page rolls back and retry works.
        api.configure(failPage2: true)
        await vm.loadMoreIfNeeded(current: vm.results.last)
        if case .failed = vm.state {} else { XCTFail("Expected .failed state on page 2 error") }
        XCTAssertEqual(api.requestedPages, [1, 2])

        api.configure(failPage2: false)
        await vm.retryLoadMore()
        XCTAssertEqual(vm.state, .loaded)
        XCTAssertEqual(vm.results.count, 10)
        XCTAssertEqual(api.requestedPages, [1, 2, 2])

        // New search supersedes generation cleanly.
        await vm.search("ios")
        XCTAssertEqual(vm.results.count, 5)
        XCTAssertTrue(vm.results.first?.id.contains("ios") == true)
    }

    // MARK: - P0-3: MetricKit Hang Diagnostics

    func testHangCallStackTreeParserExtractsHeaviestAttributedThreadAndRedactsSecrets() throws {
        let sampleTree: [String: Any] = [
            "callStacks": [
                [
                    "threadAttributed": false,
                    "callStackRootFrames": [
                        [
                            "binaryName": "BackgroundWorker",
                            "sampleCount": 2,
                            "offsetIntoBinaryTextSegment": 64,
                        ]
                    ],
                ],
                [
                    "threadAttributed": true,
                    "callStackRootFrames": [
                        [
                            "binaryName": "UIKitCore",
                            "symbolName": "-[UIApplication sendEvent:]",
                            "offsetIntoBinaryTextSegment": 4096,
                            "sampleCount": 42,
                            "subFrames": [
                                [
                                    "binaryName": "bili",
                                    "symbolName": "load https://api.bilibili.com/x/feed?SESSDATA=secret123",
                                    "offsetIntoBinaryTextSegment": 256,
                                    "sampleCount": 38,
                                ]
                            ],
                        ]
                    ],
                ],
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: sampleTree)
        let parsed = HangCallStackTreeParser.summarize(jsonData: data, maxFrames: 8)
        XCTAssertTrue(parsed.headline.contains("UIKitCore"))
        XCTAssertTrue(parsed.preview.contains("#1 bili"))
        XCTAssertFalse(parsed.preview.contains("secret123"))
        XCTAssertFalse(parsed.preview.contains("https://api.bilibili.com"))
        XCTAssertTrue(parsed.preview.contains("[redacted]"))

        let invalid = HangCallStackTreeParser.summarize(jsonData: Data("{}".utf8))
        XCTAssertEqual(invalid.headline, "无可用调用栈")
        XCTAssertEqual(invalid.preview, "")
    }

    func testHangHistogramAndRedactionHelpers() {
        let empty = HangCallStackTreeParser.summarizeHangHistogram([
            (startMs: 0, endMs: 250, count: 0),
            (startMs: 250, endMs: 500, count: 0),
        ])
        XCTAssertNil(empty)

        let populated = HangCallStackTreeParser.summarizeHangHistogram([
            (startMs: 250, endMs: 500, count: 2),
            (startMs: 500, endMs: 1200, count: 1),
        ])
        XCTAssertEqual(populated?.totalCount, 3)
        XCTAssertEqual(populated?.worstBucketEndMs, 1200)

        let redacted = HangCallStackTreeParser.redactSensitiveText(
            "Cookie: SESSDATA=abc123; bili_jct=xyz789; access_key=key000 url=https://example.com/a?b=1"
        )
        XCTAssertFalse(redacted.contains("abc123"))
        XCTAssertFalse(redacted.contains("xyz789"))
        XCTAssertFalse(redacted.contains("key000"))
        XCTAssertFalse(redacted.contains("https://example.com"))
    }

    @MainActor func testMakeHangMetricSummaryRecordMapsMarketingVersionAndBuildNumberInOrder() throws {
        let recordedAt = Date(timeIntervalSince1970: 1_798_560_000)
        let record = try XCTUnwrap(
            MainThreadHangDiagnosticsCollector.makeHangMetricSummaryRecord(
                buckets: [
                    (startMs: 250, endMs: 349, count: 3),
                    (startMs: 350, endMs: 500, count: 0),
                ],
                endDate: recordedAt,
                latestApplicationVersion: "2.3.1",
                applicationBuildVersion: "1357",
                osVersion: "iPhone OS 27.3.1 (24C101)"))

        XCTAssertEqual(record.kind, .hangMetricSummary)
        XCTAssertEqual(record.appVersion, "2.3.1")
        XCTAssertEqual(record.buildNumber, "1357")
        XCTAssertEqual(record.osVersion, "iPhone OS 27.3.1 (24C101)")
        XCTAssertEqual(record.durationMilliseconds, 349)

        let tempDir = URL.temporaryDirectory.appending(path: "HangMetricSummaryFormat-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = MainThreadHangDiagnosticsStore(storageURL: tempDir.appending(path: "reports.json"))
        store.append([record])
        let exported = store.formattedExportReport()
        XCTAssertTrue(exported.contains("| v2.3.1 (1357) | iPhone OS 27.3.1 (24C101)"))
        XCTAssertFalse(exported.contains("v1357 (2.3.1)"))

        let fallback = try XCTUnwrap(
            MainThreadHangDiagnosticsCollector.makeHangMetricSummaryRecord(
                buckets: [(startMs: 250, endMs: 300, count: 1)],
                endDate: recordedAt,
                latestApplicationVersion: "  ",
                applicationBuildVersion: nil,
                osVersion: ""))
        XCTAssertEqual(fallback.appVersion, "-")
        XCTAssertEqual(fallback.buildNumber, "-")
        XCTAssertEqual(fallback.osVersion, "-")
    }

    @MainActor func testMainThreadHangDiagnosticsStorePersistsCapsAndClears() {
        let tempDir = URL.temporaryDirectory.appending(path: "HangDiagnosticsTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appending(path: "reports.json")

        let store = MainThreadHangDiagnosticsStore(storageURL: fileURL)
        let batch = (0..<35).map { idx in
            HangDiagnosticRecord(
                id: "hang-\(idx)",
                kind: .hang,
                recordedAt: Date(timeIntervalSince1970: TimeInterval(1_700_000_000 + idx * 10)),
                appVersion: "2.2.3",
                buildNumber: "1051",
                osVersion: "iOS 27.1",
                durationMilliseconds: 300 + idx * 10,
                summary: "hang #\(idx)",
                callStackPreview: "#0 bili +0x10"
            )
        }
        store.append(batch)
        XCTAssertEqual(store.records.count, MainThreadHangDiagnosticsStore.maxRecordCount)
        XCTAssertEqual(store.records.first?.id, "hang-34")
        XCTAssertEqual(store.worstHangMilliseconds, 640)
        XCTAssertTrue(store.formattedExportReport().contains("主线程卡顿与崩溃诊断报告"))

        let reloaded = MainThreadHangDiagnosticsStore(storageURL: fileURL)
        XCTAssertEqual(reloaded.records.count, MainThreadHangDiagnosticsStore.maxRecordCount)
        XCTAssertEqual(reloaded.records.first?.id, "hang-34")

        reloaded.clearAll()
        XCTAssertTrue(reloaded.records.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    // MARK: - Build 1058: Startup Acceleration Diagnostics Dashboard

    func testStartupAccelerationPercentilesAndStageSummaries() {
        XCTAssertNil(StartupAccelerationReportBuilder.percentiles(for: []))
        let single = StartupAccelerationReportBuilder.percentiles(for: [120])
        XCTAssertEqual(single?.p50, 120)
        XCTAssertEqual(single?.p90, 120)
        XCTAssertEqual(single?.max, 120)
        XCTAssertEqual(single?.average, 120)

        let ten = StartupAccelerationReportBuilder.percentiles(for: [100, 200, 300, 400, 500, 600, 700, 800, 900, 1000])
        XCTAssertEqual(ten?.p50, 500)
        XCTAssertEqual(ten?.p90, 900)
        XCTAssertEqual(ten?.max, 1000)
        XCTAssertEqual(ten?.average, 550)

        var s1 = PlayerPerformanceSession(id: "BV1")
        s1.title = "视频一"
        s1.detailLoadMilliseconds = 40
        s1.playURLMilliseconds = 320
        s1.mediaPreparedMilliseconds = 90
        s1.prepareMilliseconds = 150
        s1.firstFramePlayerMilliseconds = 210
        s1.firstFrameTotalMilliseconds = 580

        var s2 = PlayerPerformanceSession(id: "BV2")
        s2.title = "视频二"
        s2.detailLoadMilliseconds = 60
        s2.playURLMilliseconds = 850
        s2.mediaPreparedMilliseconds = 120
        s2.prepareMilliseconds = 220
        s2.firstFramePlayerMilliseconds = 310
        s2.firstFrameTotalMilliseconds = 1120

        let stages = StartupAccelerationReportBuilder.stageSummaries(from: [s1, s2])
        XCTAssertEqual(stages.count, 6)
        let playURLStage = stages.first { $0.id == "playURL" }
        XCTAssertEqual(playURLStage?.sampleCount, 2)
        XCTAssertEqual(playURLStage?.p90Milliseconds, 850)
        let prepareToFFStage = stages.first { $0.id == "prepareToFirstFrame" }
        XCTAssertEqual(prepareToFFStage?.sampleCount, 2)
        XCTAssertEqual(prepareToFFStage?.p50Milliseconds, 60)
        XCTAssertEqual(prepareToFFStage?.p90Milliseconds, 90)

        let slow = StartupAccelerationReportBuilder.slowestSessions(from: [s1, s2], limit: 1)
        XCTAssertEqual(slow.first?.id, "BV2")

        let lowStandby = StartupStandbyStats(prewarmStarted: 3, hit: 0, missEmpty: 3, missExpired: 1, missMismatch: 0)
        let hint = StartupAccelerationReportBuilder.bottleneckHint(stages: stages, standby: lowStandby)
        XCTAssertTrue(hint.contains("PlayURL"))
        XCTAssertTrue(hint.contains("预解码池命中率仅 0%"))

        var unfinished = PlayerPerformanceSession(id: "BV3")
        unfinished.prepareMilliseconds = 4200
        let unfinishedStages = StartupAccelerationReportBuilder.stageSummaries(from: [s1, s2, unfinished])
        let report = StartupAccelerationReportBuilder.formattedReport(
            stages: unfinishedStages,
            standby: lowStandby,
            snapshots: [SWRSnapshotCounter(surface: .history, hit: 3, miss: 1, expired: 0)],
            slowSessions: slow,
            appVersion: "2.2.3",
            buildNumber: "1059")
        XCTAssertTrue(report.contains("v2.2.3 (1059)"))
        XCTAssertTrue(report.contains("播放地址 PlayURL"))
        XCTAssertTrue(report.contains("Prepare → 首帧"))
        XCTAssertTrue(report.contains("含 1 次未出帧/中断样本"))
        XCTAssertTrue(report.contains("观看记录: 命中率=75%"))
        XCTAssertFalse(report.contains("SESSDATA"))

        // Stage gap summary prints non-trivial gaps (>= 20ms) and omits sub-threshold noise.
        var gapped = PlayerPerformanceSession(id: "BV_GAP")
        let t0 = Date(timeIntervalSince1970: 1_000)
        gapped.openedAt = t0
        gapped.detailStartedAt = t0.addingTimeInterval(0.155)
        gapped.playURLStartedAt = t0.addingTimeInterval(0.160)
        gapped.playURLLoadedAt = t0.addingTimeInterval(0.200)
        gapped.playerCreatedAt = t0.addingTimeInterval(0.235)
        gapped.prepareStartedAt = t0.addingTimeInterval(0.240)
        gapped.prepareReturnedAt = t0.addingTimeInterval(0.320)
        gapped.playRequestedAt = t0.addingTimeInterval(0.325)
        let summary = StartupAccelerationReportBuilder.stageGapSummary(for: gapped)
        XCTAssertEqual(summary, "缝隙(开→详=155ms 流→播=35ms)")
        XCTAssertNil(StartupAccelerationReportBuilder.stageGapSummary(for: s1))
    }

    func testStartupAccelerationMetricsStoreCountsAndResets() {
        let store = StartupAccelerationMetricsStore()
        store.recordStandbyPrewarmStarted()
        store.recordStandbyHit()
        store.recordStandbyMissEmpty()
        store.recordStandbyMissExpired()
        store.recordStandbyMissOtherVideo()
        store.recordStandbyMissVariantMismatch()
        store.recordStandbyPressCancelled()
        store.recordStandbyEvicted()
        store.recordStandbyRejectedByPolicy()

        let standby = store.standbySnapshot()
        XCTAssertEqual(standby.prewarmStarted, 1)
        XCTAssertEqual(standby.hit, 1)
        XCTAssertEqual(standby.missMismatch, 2)
        XCTAssertEqual(standby.missOtherVideo, 1)
        XCTAssertEqual(standby.missVariantMismatch, 1)
        XCTAssertEqual(standby.pressCancelled, 1)
        XCTAssertEqual(standby.totalConsumeAttempts, 5)
        XCTAssertEqual(standby.hitRatePercent, 20)
        XCTAssertEqual(standby.evicted, 1)
        XCTAssertEqual(standby.rejectedByPolicy, 1)

        store.recordSnapshot(.hit, surface: .history)
        store.recordSnapshot(.hit, surface: .history)
        store.recordSnapshot(.miss, surface: .history)
        store.recordSnapshot(.expired, surface: .history)
        let historyCounter = store.snapshotCounters().first { $0.surface == .history }
        XCTAssertEqual(historyCounter?.hit, 2)
        XCTAssertEqual(historyCounter?.miss, 1)
        XCTAssertEqual(historyCounter?.expired, 1)
        XCTAssertEqual(historyCounter?.hitRatePercent, 50)

        store.reset()
        XCTAssertEqual(store.standbySnapshot().totalConsumeAttempts, 0)
        XCTAssertNil(store.standbySnapshot().hitRatePercent)
        XCTAssertEqual(store.snapshotCounters().first { $0.surface == .history }?.totalAttempts, 0)
    }

    func testImageURLSessionDisablesDuplicateURLCacheAndMemoryPressureEvictsNonNSCacheMemory() async {
        let imageConfig = BiliURLSessionFactory.makeImageConfiguration()
        XCTAssertNil(imageConfig.urlCache, "图片请求应由 RemoteImageFastDiskCache 单点持久化，不再双写 URLCache")
        XCTAssertEqual(imageConfig.requestCachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(DanmakuGlyphRasterPolicy.singleInstanceCacheByteLimit, 32 * 1024 * 1024)

        await BiliAPIResponseMemoryCache.shared.store(
            Data("{\"code\":0}".utf8), for: "pressure-test-key", policy: .detail)
        await ProgressiveMediaSegmentCache.shared.store(
            ProgressiveMediaCacheResponse(
                data: Data(repeating: 1, count: 1024), contentLength: 1024,
                mimeType: "video/mp4", isByteRangeAccessSupported: true),
            for: ProgressiveMediaCacheKey(url: "https://example.com/a.mp4", rangeHeader: "bytes=0-1023"))
        await DanmakuResourceCache.shared.storeDanmaku(
            [DanmakuItem(id: "p-1", time: 1, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "test")],
            for: 999_999, segmentIndex: 1)

        await ResourceCacheCenter.evictMemoryCachesForPressure()

        let apiStats = await BiliAPIResponseMemoryCache.shared.statistics()
        let progStats = await ProgressiveMediaSegmentCache.shared.statistics()
        let dmStats = await DanmakuResourceCache.shared.statistics()
        XCTAssertEqual(apiStats.count, 0)
        XCTAssertEqual(progStats.entryCount, 0)
        XCTAssertEqual(dmStats.danmakuSegmentCount, 0)
    }

    @MainActor func testMainThreadHangDiagnosticsStoreDeferredDiskLoadDoesNotBlockInitAndLoadsAsync() async {
        let tempDir = URL.temporaryDirectory.appending(path: "HangDiagDeferred-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appending(path: "reports.json")

        let writer = MainThreadHangDiagnosticsStore(storageURL: fileURL)
        writer.append([
            HangDiagnosticRecord(
                id: "hang-deferred-1", kind: .hang, recordedAt: Date(timeIntervalSince1970: 1_750_000_000),
                appVersion: "2.3.1", buildNumber: "1339", osVersion: "iOS 27.0",
                durationMilliseconds: 420, summary: "主线程阻塞 420ms", callStackPreview: "#0 bili +0x20")
        ])

        let deferred = MainThreadHangDiagnosticsStore(storageURL: fileURL, defersInitialDiskLoad: true)
        XCTAssertTrue(deferred.records.isEmpty, "冷启动延迟加载模式初始化时不应同步阻塞主线程读盘")

        deferred.loadFromDiskIfNeededAsync()
        for _ in 0..<60 where deferred.records.isEmpty {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(deferred.records.first?.id, "hang-deferred-1")
    }

    @MainActor func testPlayerPerformanceStoreSuppressesObjectWillChangeWithoutLiveUIObservers() {
        let store = PlayerPerformanceStore.shared
        store.clear()
        defer { store.clear() }

        var willChangeCount = 0
        var updatesCount = 0
        let c1 = store.objectWillChange.sink { willChangeCount += 1 }
        let c2 = store.updates.sink { _ in updatesCount += 1 }
        defer {
            c1.cancel()
            c2.cancel()
        }

        store.record(.routeOpen, metricsID: "BV1PERF00001", title: "Quiet")
        XCTAssertEqual(willChangeCount, 0, "无诊断界面订阅时不应广播 objectWillChange")
        XCTAssertEqual(updatesCount, 1, "轻量级 updates 通道应照常投递给监控器")

        store.beginLiveUIObservation()
        defer { store.endLiveUIObservation() }
        store.record(.playURLLoaded, metricsID: "BV1PERF00001", title: "Observed")
        XCTAssertEqual(willChangeCount, 1, "存在活跃诊断页时应正常通知 SwiftUI 刷新")
        XCTAssertEqual(updatesCount, 2)
    }

    // MARK: - P0-1: Theme Tint Color Cache, Cold Launch Migration & RuntimeSettingsObserver

    func testAppThemeTintColorCachesIdenticalUIColorReferencesAndNormalizedEquivalents() {
        let pinkA = AppThemeTintColor.uiColor(for: "#FB7299")
        let pinkB = AppThemeTintColor.uiColor(for: "fb7299")
        let pinkFallback = AppThemeTintColor.uiColor(for: "not-a-hex")
        XCTAssertTrue(pinkA === pinkB, "相同主题色（含大小写与 # 归一化）必须返回同一 UIColor 实例")
        XCTAssertTrue(pinkA === pinkFallback, "非法十六进制回退到默认主题色时应命中同一缓存实例")

        let customA = AppThemeTintColor.uiColor(for: "#123456")
        let customB = AppThemeTintColor.uiColor(for: "  123456 ")
        XCTAssertTrue(customA === customB, "自定义主题色也应按 normalizedHex 稳定缓存")
        XCTAssertFalse(pinkA === customA)

        XCTAssertTrue(
            AppThemeTintColor.filledSurfaceUIColor(for: "#007AFF")
                === AppThemeTintColor.filledSurfaceUIColor(for: "007aff")
        )
        XCTAssertTrue(
            AppThemeTintColor.softBadgeTextUIColor(for: "#AF52DE")
                === AppThemeTintColor.softBadgeTextUIColor(for: "af52de")
        )
        XCTAssertTrue(
            AppThemeTintColor.swatchCheckmarkUIColor(for: "#34C759")
                === AppThemeTintColor.swatchCheckmarkUIColor(for: "34c759")
        )

        XCTAssertEqual(
            AppThemeTintColor.color(for: "#FB7299"),
            AppThemeTintColor.color(for: "fb7299")
        )
        XCTAssertEqual(
            AppThemeTintColor.filledSurfaceColor(for: "#007AFF"),
            AppThemeTintColor.filledSurfaceColor(for: "007aff")
        )
        XCTAssertEqual(
            AppThemeTintColor.softBadgeTextColor(for: "#AF52DE"),
            AppThemeTintColor.softBadgeTextColor(for: "af52de")
        )
    }

    @MainActor func testColdLaunchMigrationCleansRetiredKeysOnceAndSkipsScanningOnSubsequentLaunch() throws {
        let suiteName = "P0ColdLaunchMigration.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(RetiredKeyTrackingUserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let retiredKeys = Set(LibraryStore.retiredExperimentKeys)
        let sampleRetiredKey = try XCTUnwrap(LibraryStore.retiredExperimentKeys.first)
        defaults.set(true, forKey: sampleRetiredKey)
        defaults.set(1, forKey: LibraryStore.coldLaunchMigrationVersionKey)
        defaults.setTrackedKeys(retiredKeys)

        // Upgrading from v1 -> v2 cleans retired keys once and records target version 2.
        let firstStore = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(firstStore.didSkipColdLaunchMigrationOnInit)
        XCTAssertEqual(defaults.integer(forKey: LibraryStore.coldLaunchMigrationVersionKey), 2)
        XCTAssertGreaterThan(defaults.retiredReadCount, 0)
        XCTAssertEqual(defaults.retiredRemoveCount, 1)
        XCTAssertNil(defaults.object(forKey: sampleRetiredKey))

        // Subsequent cold launch hits version >= 2 fast path and performs zero scans over retiredExperimentKeys.
        defaults.resetCounters()
        let secondStore = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(secondStore.didSkipColdLaunchMigrationOnInit)
        XCTAssertEqual(defaults.retiredReadCount, 0, "二次冷启动不得再遍历 ~145 个 retiredExperimentKeys")
        XCTAssertEqual(defaults.retiredRemoveCount, 0)
    }

    @MainActor func testLoadProbeSnapshotsOnInitDefersDecodingAsyncAndDoesNotClobberNewerWrite() async throws {
        let suiteName = "P0ProbeDeferred.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let sample = PlaybackCDNProbeResult(
            preference: .ali, elapsedMilliseconds: 32, didSucceed: true, errorDescription: nil,
            probeMode: .realPlaybackURL)
        let persisted = PlaybackCDNProbeSnapshot(
            probedAt: Date(timeIntervalSince1970: 1_760_000_000), recommendedPreference: .ali, results: [sample])
        let encoded = try JSONEncoder.bili.encode(persisted)
        defaults.set(encoded, forKey: LibraryStore.playbackCDNProbeSnapshotKey)

        let store = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(store.hasLoadedProbeSnapshots, "探测快照应异步延迟解码，不阻塞冷启动 init")

        for _ in 0..<100 where !store.hasLoadedProbeSnapshots {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(store.hasLoadedProbeSnapshots)
        XCTAssertEqual(store.playbackCDNProbeSnapshot, persisted)

        // Newer write before background decode finishes must not be overwritten.
        let newerSample = PlaybackCDNProbeResult(
            preference: .cos, elapsedMilliseconds: 18, didSucceed: true, errorDescription: nil,
            probeMode: .realPlaybackURL)
        let newer = PlaybackCDNProbeSnapshot(
            probedAt: Date(timeIntervalSince1970: 1_760_001_000), recommendedPreference: .cos, results: [newerSample])
        let storeWithEarlyWrite = LibraryStore(userDefaults: defaults)
        storeWithEarlyWrite.setPlaybackCDNProbeSnapshot(newer)
        for _ in 0..<100 where !storeWithEarlyWrite.hasLoadedProbeSnapshots {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(storeWithEarlyWrite.playbackCDNProbeSnapshot?.recommendedPreference, .cos)
    }

    @MainActor func testRuntimeSettingsObserverAvoidsSnapshotRebuildOnUnrelatedMutations() async throws {
        let suiteName = "P0RuntimeSettingsObserver.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let libraryStore = LibraryStore(userDefaults: defaults)
        let rootStore = RootRuntimeSettingsStore()
        rootStore.bind(libraryStore)
        let homeStore = HomeRuntimeSettingsStore()
        homeStore.bind(libraryStore)

        XCTAssertEqual(rootStore.snapshotBuildCount, 1)
        XCTAssertEqual(homeStore.snapshotBuildCount, 1)

        // Unrelated mutations across playback, overlay, account, and sibling navigation fields
        // must not trigger snapshot reconstruction.
        libraryStore.setPreferredVideoQuality(80)
        libraryStore.setDanmakuEnabled(!libraryStore.danmakuEnabled)
        libraryStore.setShowsHotSearches(!libraryStore.showsHotSearches)
        libraryStore.recordAccountLibraryChange(purpose: .historyRead)
        for _ in 0..<2 {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
        XCTAssertEqual(rootStore.snapshotBuildCount, 1, "无关变更不应触发 RootRuntimeSettingsSnapshot 重建")
        XCTAssertEqual(homeStore.snapshotBuildCount, 1, "无关变更不应触发 HomeRuntimeSettingsSnapshot 重建")

        // Relevant mutation rebuilds only the matching observer.
        _ = libraryStore.setAppTintColorHex("#007AFF")
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
        XCTAssertEqual(rootStore.snapshotBuildCount, 2)
        XCTAssertEqual(rootStore.appTintColorHex, "#007AFF")
        XCTAssertEqual(homeStore.snapshotBuildCount, 1)
    }
}
