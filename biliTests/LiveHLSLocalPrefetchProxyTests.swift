import Foundation
import XCTest
import os

@testable import bili

final class LiveHLSLocalPrefetchProxyTests: XCTestCase {
    private let wifiEnv = PlaybackEnvironment(
        networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
    private let cellularEnv = PlaybackEnvironment(
        networkClass: .cellular, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
    private let constrainedEnv = PlaybackEnvironment(
        networkClass: .constrained, isLowPowerModeEnabled: false, isThermallyConstrained: false,
        thermalPressure: .nominal)
    private let lowPowerEnv = PlaybackEnvironment(
        networkClass: .wifi, isLowPowerModeEnabled: true, isThermallyConstrained: false, thermalPressure: .nominal)

    func testLiveHLSLocalPrefetchPolicyOnlyActivatesForRemoteFMP4LiveStreams() {
        let remoteURL = URL(string: "https://d1--cn-gotcha01.bilivideo.com/live-bvc/1234/live.m3u8?expires=999")!
        let loopbackURL = URL(string: "http://127.0.0.1:8080/live.m3u8")!

        XCTAssertTrue(
            LiveHLSLocalPrefetchPolicy.shouldUsePrefetchProxy(
                url: remoteURL, isLiveStream: true, isLiveHLS: true, formatName: "fmp4", environment: wifiEnv))
        XCTAssertTrue(
            LiveHLSLocalPrefetchPolicy.shouldUsePrefetchProxy(
                url: remoteURL, isLiveStream: true, isLiveHLS: true, formatName: "FMP4", environment: cellularEnv))

        // Accepts both fMP4 and HLS-TS live streams while rejecting FLV, non-live VOD, loopback, low power, and constrained networks.
        XCTAssertTrue(
            LiveHLSLocalPrefetchPolicy.shouldUsePrefetchProxy(
                url: remoteURL, isLiveStream: true, isLiveHLS: true, formatName: "ts", environment: wifiEnv))
        XCTAssertTrue(
            LiveHLSLocalPrefetchPolicy.shouldUsePrefetchProxy(
                url: remoteURL, isLiveStream: true, isLiveHLS: true, formatName: "TS", environment: cellularEnv))
        XCTAssertFalse(
            LiveHLSLocalPrefetchPolicy.shouldUsePrefetchProxy(
                url: remoteURL, isLiveStream: true, isLiveHLS: true, formatName: "flv", environment: wifiEnv))
        XCTAssertFalse(
            LiveHLSLocalPrefetchPolicy.shouldUsePrefetchProxy(
                url: remoteURL, isLiveStream: true, isLiveHLS: true, formatName: nil, environment: wifiEnv))
        XCTAssertFalse(
            LiveHLSLocalPrefetchPolicy.shouldUsePrefetchProxy(
                url: remoteURL, isLiveStream: false, isLiveHLS: true, formatName: "fmp4", environment: wifiEnv))
        XCTAssertFalse(
            LiveHLSLocalPrefetchPolicy.shouldUsePrefetchProxy(
                url: loopbackURL, isLiveStream: true, isLiveHLS: true, formatName: "fmp4", environment: wifiEnv))
        XCTAssertFalse(
            LiveHLSLocalPrefetchPolicy.shouldUsePrefetchProxy(
                url: remoteURL, isLiveStream: true, isLiveHLS: true, formatName: "fmp4", environment: lowPowerEnv))
        XCTAssertFalse(
            LiveHLSLocalPrefetchPolicy.shouldUsePrefetchProxy(
                url: remoteURL, isLiveStream: true, isLiveHLS: true, formatName: "fmp4", environment: constrainedEnv))
    }

    func testLiveHLSManifestRewriterRewritesInitAndPrefetchesOnlyLatestLiveEdgeSegments() {
        let playlist = """
            #EXTM3U
            #EXT-X-VERSION:7
            #EXT-X-TARGETDURATION:2
            #EXT-X-MEDIA-SEQUENCE:401
            #EXT-X-MAP:URI="h401.m4s?token=init"
            #EXTINF:1.000,
            401.m4s?sign=a
            #EXTINF:1.000,
            402.m4s?sign=b
            #EXTINF:1.000,
            403.m4s?sign=c
            #EXTINF:1.000,
            404.m4s?sign=d
            """
        let baseURL = URL(string: "https://cn-gd-edge.bilivideo.com/live-bvc/room/index.m3u8?expires=1")!
        var resourceIndex = 0
        var mappedResources: [String: URL] = [:]

        let result = LiveHLSManifestRewriter.rewrite(
            playlistText: playlist,
            resolvedPlaylistURL: baseURL,
            maxPrefetchMediaSegments: 2,
            registerPlaylist: { "/playlist/\($0.lastPathComponent)" },
            registerResource: { url, isInit in
                resourceIndex += 1
                let path = isInit ? "/init/\(resourceIndex).m4s" : "/seg/\(resourceIndex).m4s"
                mappedResources[path] = url
                return path
            })

        XCTAssertFalse(result.isMasterPlaylist)
        XCTAssertTrue(result.isFMP4MediaPlaylist)
        XCTAssertEqual(result.initMapURL?.absoluteString, "https://cn-gd-edge.bilivideo.com/live-bvc/room/h401.m4s?token=init")
        XCTAssertEqual(result.mediaSegmentURLs.count, 4)
        XCTAssertTrue(result.rewrittenPlaylist.contains("#EXT-X-MAP:URI=\"/init/1.m4s\""))
        XCTAssertTrue(result.rewrittenPlaylist.contains("#EXT-X-MEDIA-SEQUENCE:401"))
        XCTAssertTrue(result.rewrittenPlaylist.contains("/seg/5.m4s"))

        // Only init + latest 2 live-edge segments (403, 404) are prefetched — never old segments 401/402.
        XCTAssertEqual(result.prefetchTargets.count, 3)
        XCTAssertEqual(result.prefetchTargets[0].isInit, true)
        XCTAssertEqual(result.prefetchTargets[1].url.lastPathComponent, "403.m4s")
        XCTAssertEqual(result.prefetchTargets[2].url.lastPathComponent, "404.m4s")

        // Master playlist variant URIs are rewritten to local playlist routes.
        let master = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=4500000
            sub/live_4k.m3u8?k=1
            """
        let masterResult = LiveHLSManifestRewriter.rewrite(
            playlistText: master,
            resolvedPlaylistURL: baseURL,
            registerPlaylist: { _ in "/playlist/1.m3u8" },
            registerResource: { _, _ in "/seg/unused.m4s" })
        XCTAssertTrue(masterResult.isMasterPlaylist)
        XCTAssertFalse(masterResult.isFMP4MediaPlaylist)
        XCTAssertTrue(masterResult.rewrittenPlaylist.contains("/playlist/1.m3u8"))
        XCTAssertTrue(masterResult.prefetchTargets.isEmpty)
    }

    func testLiveHLSNodeHealthTrackerRanksFastestCoolsDownAndBansAfterTwoConsecutiveFailures() {
        let nodeA = URL(string: "https://cdn-a.bilivideo.com/live.m3u8")!
        let nodeB = URL(string: "https://cdn-b.bilivideo.com/live.m3u8")!
        let nodeC = URL(string: "https://cdn-c.bilivideo.com/live.m3u8")!
        let tracker = LiveHLSNodeHealthTracker(candidates: [nodeA, nodeB, nodeC])

        tracker.recordSuccess(url: nodeA, elapsedMilliseconds: 240)
        tracker.recordSuccess(url: nodeB, elapsedMilliseconds: 65)
        XCTAssertEqual(tracker.orderedCandidates(now: 100), [nodeB, nodeA, nodeC])

        // Single failure puts nodeB in 30s cooldown, demoting it behind healthy nodes.
        tracker.recordFailure(url: nodeB, now: 100)
        XCTAssertFalse(tracker.health(for: nodeB).isBanned)
        XCTAssertEqual(tracker.orderedCandidates(now: 105).first, nodeA)

        // Second consecutive failure bans nodeB for the session even after 30s passes.
        tracker.recordFailure(url: nodeB, now: 135)
        XCTAssertTrue(tracker.health(for: nodeB).isBanned)
        XCTAssertEqual(tracker.orderedCandidates(now: 500).last, nodeB)

        // If every host ends up banned, tracker reopens gracefully instead of returning empty.
        tracker.recordFailure(url: nodeA, now: 500)
        tracker.recordFailure(url: nodeA, now: 501)
        tracker.recordFailure(url: nodeC, now: 500)
        tracker.recordFailure(url: nodeC, now: 501)
        XCTAssertEqual(tracker.orderedCandidates(now: 505).count, 3)
    }

    func testLiveHLSLocalPrefetchProxyFailsOverRewritesPrefetchesAndCoalescesEndToEnd() async throws {
        let primaryPlaylist = URL(string: "https://cdn-bad.bilivideo.com/live/room.m3u8")!
        let backupPlaylist = URL(string: "https://cdn-good.bilivideo.com/live/room.m3u8")!
        let initURL = URL(string: "https://cdn-good.bilivideo.com/live/init.mp4")!
        let seg1URL = URL(string: "https://cdn-good.bilivideo.com/live/seg1.m4s")!
        let seg2URL = URL(string: "https://cdn-good.bilivideo.com/live/seg2.m4s")!
        let seg3URL = URL(string: "https://cdn-good.bilivideo.com/live/seg3.m4s")!

        let initData = Data(repeating: 0x11, count: 4096)
        let seg1Data = Data(repeating: 0x22, count: 8192)
        let seg2Data = Data(repeating: 0x33, count: 16_384)
        let seg3Data = Data(repeating: 0x44, count: 24_576)
        let m3u8 = """
            #EXTM3U
            #EXT-X-VERSION:7
            #EXT-X-TARGETDURATION:2
            #EXT-X-MEDIA-SEQUENCE:1
            #EXT-X-MAP:URI="init.mp4"
            #EXTINF:1.0,
            seg1.m4s
            #EXTINF:1.0,
            seg2.m4s
            #EXTINF:1.0,
            seg3.m4s
            """

        let fetcher = MockLiveHLSFetcher(
            responses: [
                backupPlaylist: LiveHLSUpstreamResponse(
                    data: Data(m3u8.utf8), finalURL: backupPlaylist, statusCode: 200,
                    contentType: "application/vnd.apple.mpegurl"),
                initURL: LiveHLSUpstreamResponse(
                    data: initData, finalURL: initURL, statusCode: 200, contentType: "video/mp4"),
                seg1URL: LiveHLSUpstreamResponse(
                    data: seg1Data, finalURL: seg1URL, statusCode: 200, contentType: "video/mp4"),
                seg2URL: LiveHLSUpstreamResponse(
                    data: seg2Data, finalURL: seg2URL, statusCode: 200, contentType: "video/mp4"),
                seg3URL: LiveHLSUpstreamResponse(
                    data: seg3Data, finalURL: seg3URL, statusCode: 200, contentType: "video/mp4"),
            ],
            failingURLs: [primaryPlaylist])

        let proxy = try LiveHLSLocalPrefetchProxy(
            primaryURL: primaryPlaylist,
            fallbackURLs: [backupPlaylist],
            headers: ["Referer": "https://live.bilibili.com/1"],
            metricsID: "live-test-room",
            fetcher: fetcher)
        let localPlaylistURL = try await proxy.start()
        defer { proxy.stop() }

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }

        // 1. Playlist GET fails over from cdn-bad -> cdn-good and kicks off prefetch for init + seg2 + seg3.
        let (playlistData, playlistResp) = try await session.data(from: localPlaylistURL)
        let httpPlaylist = try XCTUnwrap(playlistResp as? HTTPURLResponse)
        XCTAssertEqual(httpPlaylist.statusCode, 200)
        XCTAssertEqual(httpPlaylist.value(forHTTPHeaderField: "Cache-Control"), "no-store")
        let rewrittenText = try XCTUnwrap(String(data: playlistData, encoding: .utf8))
        let lines = rewrittenText.split(separator: "\n").map(String.init)
        let initLine = try XCTUnwrap(lines.first { $0.hasPrefix("#EXT-X-MAP:URI=\"") })
        let initPath = initLine.replacingOccurrences(of: "#EXT-X-MAP:URI=\"", with: "")
            .replacingOccurrences(of: "\"", with: "")
        let segmentPaths = lines.filter { $0.hasPrefix("/seg/") }
        XCTAssertEqual(segmentPaths.count, 3)

        // Allow background prefetches to finish.
        try await Task.sleep(for: .milliseconds(120))

        // 2. Request init & latest segments (seg2, seg3) -> served directly from prefetch cache with ZERO duplicate upstream GETs!
        let baseURL = localPlaylistURL.deletingLastPathComponent()
        let (gotInit, _) = try await session.data(from: baseURL.appendingPathComponent(String(initPath.dropFirst())))
        let (gotSeg2, _) = try await session.data(
            from: baseURL.appendingPathComponent(String(segmentPaths[1].dropFirst())))
        let (gotSeg3, _) = try await session.data(
            from: baseURL.appendingPathComponent(String(segmentPaths[2].dropFirst())))
        XCTAssertEqual(gotInit, initData)
        XCTAssertEqual(gotSeg2, seg2Data)
        XCTAssertEqual(gotSeg3, seg3Data)

        // 3. Verify HTTP Range support on cached init.mp4 (returns 206 with exact subrange).
        var rangeReq = URLRequest(url: baseURL.appendingPathComponent(String(initPath.dropFirst())))
        rangeReq.setValue("bytes=100-199", forHTTPHeaderField: "Range")
        let (rangeData, rangeResp) = try await session.data(for: rangeReq)
        let httpRange = try XCTUnwrap(rangeResp as? HTTPURLResponse)
        XCTAssertEqual(httpRange.statusCode, 206)
        XCTAssertEqual(rangeData, Data(initData[100..<200]))

        let metrics = await proxy.metricsSnapshot()
        XCTAssertEqual(metrics.playlistCount, 1)
        XCTAssertEqual(metrics.failovers, 1)
        XCTAssertGreaterThanOrEqual(metrics.cacheHits + metrics.coalescedHits, 3)
        XCTAssertEqual(fetcher.fetchCount(for: initURL), 1, "init.mp4 should be fetched upstream exactly once")
        XCTAssertEqual(fetcher.fetchCount(for: seg2URL), 1, "seg2.m4s should be fetched upstream exactly once")
        XCTAssertEqual(fetcher.fetchCount(for: seg3URL), 1, "seg3.m4s should be fetched upstream exactly once")
    }

    func testLiveHLSLocalPrefetchProxyReusesWarmStartupPlaylistAndPrewarmedSegmentsWithoutDuplicatePlaylistFetch() async throws {
        let playlistURL = URL(string: "https://warm-cdn.example.com/live/master.m3u8?token=abc")!
        let initURL = URL(string: "https://warm-cdn.example.com/live/init.mp4")!
        let seg1URL = URL(string: "https://warm-cdn.example.com/live/seg1.m4s")!
        let seg2URL = URL(string: "https://warm-cdn.example.com/live/seg2.m4s")!
        let seg3URL = URL(string: "https://warm-cdn.example.com/live/seg3.m4s")!
        let seg4URL = URL(string: "https://warm-cdn.example.com/live/seg4.m4s")!
        let playlistText = """
            #EXTM3U
            #EXT-X-VERSION:7
            #EXT-X-TARGETDURATION:2
            #EXT-X-MAP:URI="init.mp4"
            #EXTINF:2.0,
            seg1.m4s
            #EXTINF:2.0,
            seg2.m4s
            #EXTINF:2.0,
            seg3.m4s
            #EXTINF:2.0,
            seg4.m4s
            """
        let initData = Data("warm-init".utf8)
        let seg2Data = Data("warm-seg2".utf8)
        let seg3Data = Data("warm-seg3".utf8)
        let seg4Data = Data("warm-seg4".utf8)

        let fetcher = MockLiveHLSFetcher(responses: [
            playlistURL: LiveHLSUpstreamResponse(
                data: Data(playlistText.utf8), finalURL: playlistURL, statusCode: 200,
                contentType: "application/vnd.apple.mpegurl"),
            initURL: LiveHLSUpstreamResponse(data: initData, finalURL: initURL, statusCode: 200, contentType: "video/mp4"),
            seg1URL: LiveHLSUpstreamResponse(data: Data("warm-seg1".utf8), finalURL: seg1URL, statusCode: 200, contentType: "video/mp4"),
            seg2URL: LiveHLSUpstreamResponse(data: seg2Data, finalURL: seg2URL, statusCode: 200, contentType: "video/mp4"),
            seg3URL: LiveHLSUpstreamResponse(data: seg3Data, finalURL: seg3URL, statusCode: 200, contentType: "video/mp4"),
            seg4URL: LiveHLSUpstreamResponse(data: seg4Data, finalURL: seg4URL, statusCode: 200, contentType: "video/mp4"),
        ])

        let prefetchStore = LiveHLSSegmentPrefetchStore()
        for (url, isInit, data) in [(initURL, true, initData), (seg2URL, false, seg2Data), (seg3URL, false, seg3Data), (seg4URL, false, seg4Data)] {
            await prefetchStore.schedulePrefetch(url: url, isInit: isInit) { (data, "video/mp4") }
        }
        try await Task.sleep(for: .milliseconds(30))

        let warmStartup = LiveHLSWarmStartupPayload(
            playlist: LiveHLSWarmPlaylist(
                requestedURL: playlistURL, finalURL: playlistURL, playlistText: playlistText,
                fetchedAt: CACurrentMediaTime()),
            prefetchStore: prefetchStore)

        let proxy = try LiveHLSLocalPrefetchProxy(
            primaryURL: playlistURL, fallbackURLs: [], headers: ["Referer": "https://live.bilibili.com/1"],
            metricsID: "live-warm-test", warmStartup: warmStartup, fetcher: fetcher)
        let localPlaylistURL = try await proxy.start()
        defer { proxy.stop() }

        let session = URLSession(configuration: .ephemeral)
        let (firstPlaylistData, _) = try await session.data(from: localPlaylistURL)
        let firstPlaylist = try XCTUnwrap(String(data: firstPlaylistData, encoding: .utf8))
        XCTAssertEqual(fetcher.fetchCount(for: playlistURL), 0, "First playlist GET should reuse probed M3U8")

        let lines = firstPlaylist.components(separatedBy: .newlines)
        let initPath = try XCTUnwrap(lines.first { $0.hasPrefix("#EXT-X-MAP:URI=") })
            .replacingOccurrences(of: "#EXT-X-MAP:URI=\"", with: "").replacingOccurrences(of: "\"", with: "")
        let segmentPaths = lines.filter { $0.hasPrefix("/seg/") }
        XCTAssertEqual(segmentPaths.count, 4)

        let baseURL = localPlaylistURL.deletingLastPathComponent()
        let (gotInit, _) = try await session.data(from: baseURL.appendingPathComponent(String(initPath.dropFirst())))
        let (gotSeg2, _) = try await session.data(from: baseURL.appendingPathComponent(String(segmentPaths[1].dropFirst())))
        XCTAssertEqual(gotInit, initData)
        XCTAssertEqual(gotSeg2, seg2Data)

        let metrics = await proxy.metricsSnapshot()
        XCTAssertEqual(metrics.onDemandMisses, 0)
        XCTAssertGreaterThanOrEqual(metrics.cacheHits + metrics.coalescedHits, 2)

        _ = try await session.data(from: localPlaylistURL)
        XCTAssertEqual(fetcher.fetchCount(for: playlistURL), 1, "Second playlist GET should fetch live refresh from upstream")
    }

    func testLiveHLSLocalPrefetchProxyRewritesTSPlaylistAndFailsOverSegmentAcrossHosts() async throws {
        let primaryPlaylist = URL(string: "https://cdn-a.bilivideo.com/live-bvc/room/index.m3u8?expires=1")!
        let backupPlaylist = URL(string: "https://cdn-b.bilivideo.com/live-bvc/room/index.m3u8?expires=1")!
        let seg1Primary = URL(string: "https://cdn-a.bilivideo.com/live-bvc/room/101.ts?sign=ok")!
        let seg2Primary = URL(string: "https://cdn-a.bilivideo.com/live-bvc/room/102.ts?sign=ok")!
        let seg3Primary = URL(string: "https://cdn-a.bilivideo.com/live-bvc/room/103.ts?sign=ok")!
        let seg1Backup = URL(string: "https://cdn-b.bilivideo.com/live-bvc/room/101.ts?sign=ok")!
        let tsPayload = Data("ts-segment-bytes".utf8)
        let tsM3U8 = """
            #EXTM3U
            #EXT-X-VERSION:3
            #EXT-X-TARGETDURATION:2
            #EXT-X-MEDIA-SEQUENCE:101
            #EXTINF:2.0,
            101.ts?sign=ok
            #EXTINF:2.0,
            102.ts?sign=ok
            #EXTINF:2.0,
            103.ts?sign=ok
            """

        // Verify TS manifest rewriter marks playlist prefetchable with no init map.
        let rewrittenCheck = LiveHLSManifestRewriter.rewrite(
            playlistText: tsM3U8,
            resolvedPlaylistURL: primaryPlaylist,
            maxPrefetchMediaSegments: 2,
            registerPlaylist: { $0.absoluteString },
            registerResource: { url, _ in "/seg/\(url.lastPathComponent)" })
        XCTAssertFalse(rewrittenCheck.isFMP4MediaPlaylist)
        XCTAssertTrue(rewrittenCheck.isTransportStreamMediaPlaylist)
        XCTAssertTrue(rewrittenCheck.isPrefetchableMediaPlaylist)
        XCTAssertEqual(rewrittenCheck.prefetchTargets.map(\.url.lastPathComponent), ["102.ts", "103.ts"])

        // Primary host serves playlist but times out on 101.ts -> proxy seamlessly fails over to cdn-b/101.ts.
        let fetcher = MockLiveHLSFetcher(
            responses: [
                primaryPlaylist: LiveHLSUpstreamResponse(
                    data: Data(tsM3U8.utf8), finalURL: primaryPlaylist, statusCode: 200,
                    contentType: "application/vnd.apple.mpegurl"),
                seg1Backup: LiveHLSUpstreamResponse(
                    data: tsPayload, finalURL: seg1Backup, statusCode: 200, contentType: "video/mp2t"),
                seg2Primary: LiveHLSUpstreamResponse(
                    data: tsPayload, finalURL: seg2Primary, statusCode: 200, contentType: "video/mp2t"),
                seg3Primary: LiveHLSUpstreamResponse(
                    data: tsPayload, finalURL: seg3Primary, statusCode: 200, contentType: "video/mp2t"),
            ],
            failingURLs: [seg1Primary])

        let proxy = try LiveHLSLocalPrefetchProxy(
            primaryURL: primaryPlaylist,
            fallbackURLs: [backupPlaylist],
            headers: ["Referer": "https://live.bilibili.com/1"],
            metricsID: "live-ts-failover",
            fetcher: fetcher)
        let localPlaylistURL = try await proxy.start()
        defer { proxy.stop() }

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (playlistData, _) = try await session.data(from: localPlaylistURL)
        let lines = try XCTUnwrap(String(data: playlistData, encoding: .utf8))
            .split(separator: "\n").map(String.init)
        let segmentPaths = lines.filter { $0.hasPrefix("/seg/") }
        XCTAssertEqual(segmentPaths.count, 3)

        let baseURL = localPlaylistURL.deletingLastPathComponent()
        let (gotSeg1, resp1) = try await session.data(
            from: baseURL.appendingPathComponent(String(segmentPaths[0].dropFirst())))
        let httpResp1 = try XCTUnwrap(resp1 as? HTTPURLResponse)
        XCTAssertEqual(httpResp1.statusCode, 200)
        XCTAssertEqual(httpResp1.value(forHTTPHeaderField: "Content-Type"), "video/mp2t")
        XCTAssertEqual(gotSeg1, tsPayload)
        XCTAssertEqual(fetcher.fetchCount(for: seg1Primary), 1)
        XCTAssertEqual(fetcher.fetchCount(for: seg1Backup), 1)

        let metrics = await proxy.metricsSnapshot()
        XCTAssertGreaterThanOrEqual(metrics.failovers, 1)
    }

    func testLiveHLSSegmentPrefetchStoreIgnoresStalePrefetchAfterInvalidationAndPreservesConcurrencyBudget() async throws {
        let store = LiveHLSSegmentPrefetchStore(maxPrefetchConcurrency: 1)
        let staleURL = try XCTUnwrap(URL(string: "https://cdn-live.example.invalid/stale-1.m4s"))
        let activeURL = try XCTUnwrap(URL(string: "https://cdn-live.example.invalid/active-2.m4s"))
        let blockedURL = try XCTUnwrap(URL(string: "https://cdn-live.example.invalid/blocked-3.m4s"))

        let staleGate = LivePrefetchTestGate()
        let staleStarted = LivePrefetchTestGate()
        let activeGate = LivePrefetchTestGate()
        let activeStarted = LivePrefetchTestGate()
        let blockedStarts = OSAllocatedUnfairLock(initialState: 0)

        await store.schedulePrefetch(url: staleURL, isInit: false) {
            staleStarted.open()
            await staleGate.wait()
            return (Data("stale-bytes".utf8), "video/mp4")
        }
        await staleStarted.wait()

        // Invalidate resets entries & concurrency budget for the new generation.
        await store.invalidateAll()

        await store.schedulePrefetch(url: activeURL, isInit: false) {
            activeStarted.open()
            await activeGate.wait()
            return (Data("active-bytes".utf8), "video/mp4")
        }
        await activeStarted.wait()

        // Release stale prefetch from the previous generation.
        staleGate.open()
        try await Task.sleep(for: .milliseconds(30))

        // Budget must still be saturated by activeURL, so blockedURL must not start,
        // and staleURL must not be stored or counted in prefetchCompleted.
        await store.schedulePrefetch(url: blockedURL, isInit: false) {
            blockedStarts.withLock { $0 += 1 }
            return (Data("blocked".utf8), "video/mp4")
        }
        try await Task.sleep(for: .milliseconds(25))

        let midMetrics = await store.metrics(playlistCount: 0, failovers: 0)
        XCTAssertEqual(blockedStarts.withLock { $0 }, 0)
        XCTAssertEqual(midMetrics.prefetchCompleted, 0)
        XCTAssertEqual(midMetrics.cachedEntryCount, 0)

        activeGate.open()
        try await Task.sleep(for: .milliseconds(30))
        let finalMetrics = await store.metrics(playlistCount: 0, failovers: 0)
        XCTAssertEqual(finalMetrics.prefetchCompleted, 1)
        XCTAssertEqual(finalMetrics.cachedEntryCount, 1)
        XCTAssertEqual(finalMetrics.cachedBytes, Data("active-bytes".utf8).count)
    }

    func testLiveHLSSegmentPrefetchStoreInFlightFetchOrJoinDoesNotRepopulateAfterInvalidation() async throws {
        let store = LiveHLSSegmentPrefetchStore()
        let url = try XCTUnwrap(URL(string: "https://cdn-live.example.invalid/inflight-fetch.m4s"))
        let gate = LivePrefetchTestGate()
        let started = LivePrefetchTestGate()

        let fetchTask = Task {
            try await store.fetchOrJoin(url: url, isInit: false) {
                started.open()
                await gate.wait()
                return (Data("pre-invalidation".utf8), "video/mp4")
            }
        }
        await started.wait()
        await store.invalidateAll()
        gate.open()

        let delivered = try await fetchTask.value
        XCTAssertEqual(delivered.data, Data("pre-invalidation".utf8))
        let metrics = await store.metrics(playlistCount: 0, failovers: 0)
        XCTAssertEqual(metrics.cachedEntryCount, 0)
        XCTAssertEqual(metrics.cachedBytes, 0)
    }
}

private final class LivePrefetchTestGate: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (open: false, waiters: [CheckedContinuation<Void, Never>]()))
    func wait() async {
        await withCheckedContinuation { continuation in
            let now = state.withLock { s -> Bool in
                if s.open { return true }
                s.waiters.append(continuation)
                return false
            }
            if now { continuation.resume() }
        }
    }
    func open() {
        let waiters = state.withLock { s -> [CheckedContinuation<Void, Never>] in
            guard !s.open else { return [] }
            s.open = true
            let pending = s.waiters
            s.waiters.removeAll(keepingCapacity: false)
            return pending
        }
        waiters.forEach { $0.resume() }
    }
}

private final class MockLiveHLSFetcher: LiveHLSUpstreamFetcher, @unchecked Sendable {
    private let responses: [URL: LiveHLSUpstreamResponse]
    private let failingURLs: Set<URL>
    private let countsLock = OSAllocatedUnfairLock(initialState: [URL: Int]())

    init(responses: [URL: LiveHLSUpstreamResponse], failingURLs: Set<URL> = []) {
        self.responses = responses
        self.failingURLs = failingURLs
    }

    func fetch(url: URL, headers: [String: String], timeout: TimeInterval) async throws -> LiveHLSUpstreamResponse {
        countsLock.withLock { $0[url, default: 0] += 1 }
        try? await Task.sleep(for: .milliseconds(10))
        if failingURLs.contains(url) {
            throw URLError(.timedOut)
        }
        guard let response = responses[url] else {
            return LiveHLSUpstreamResponse(data: Data(), finalURL: url, statusCode: 404, contentType: "text/plain")
        }
        return response
    }

    func fetchCount(for url: URL) -> Int {
        countsLock.withLock { $0[url, default: 0] }
    }
}
