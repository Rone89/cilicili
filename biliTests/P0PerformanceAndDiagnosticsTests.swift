import Foundation
import XCTest
import os

@testable import bili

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
}
