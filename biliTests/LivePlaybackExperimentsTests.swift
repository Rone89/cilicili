import XCTest

@testable import bili

@MainActor final class LivePlaybackExperimentsTests: XCTestCase {
    func testDefaultLiveQualityUses1080PBlueRay() { XCTAssertEqual(LiveStreamQuality.defaultPreferredQN, 400) }
    func testLiveHLSFastStartKeepsShortBufferForDirectLiveStream() {
        XCTAssertTrue(LiveHLSFastStartPolicy.activatesForDirectLiveHLS(isDirectLiveHLS: true, isLiveStream: true))
        XCTAssertFalse(LiveHLSFastStartPolicy.activatesForDirectLiveHLS(isDirectLiveHLS: true, isLiveStream: false))
        XCTAssertFalse(LiveHLSFastStartPolicy.activatesForDirectLiveHLS(isDirectLiveHLS: false, isLiveStream: true))
    }
    func testLiveHLSFastStartUsesImmediatePlaybackOnlyBeforeFirstFrame() {
        XCTAssertTrue(
            LiveHLSFastStartPolicy.usesImmediatePlayback(
                isDirectLiveHLS: true, isLiveStream: true, isStartupFastStartActive: true))
        XCTAssertFalse(
            LiveHLSFastStartPolicy.usesImmediatePlayback(
                isDirectLiveHLS: true, isLiveStream: true, isStartupFastStartActive: false))
        XCTAssertFalse(
            LiveHLSFastStartPolicy.usesImmediatePlayback(
                isDirectLiveHLS: false, isLiveStream: true, isStartupFastStartActive: true))
    }
    func testLiveHLSFastStartDisablesStallWaitOnlyDuringDirectLiveStartup() {
        XCTAssertFalse(
            LiveHLSFastStartPolicy.waitsToMinimizeStallingDuringStartup(
                isDirectLiveHLS: true, isLiveStream: true, isStartupFastStartActive: true, fallback: true))
        XCTAssertTrue(
            LiveHLSFastStartPolicy.waitsToMinimizeStallingDuringStartup(
                isDirectLiveHLS: true, isLiveStream: true, isStartupFastStartActive: false, fallback: true))
        XCTAssertTrue(
            LiveHLSFastStartPolicy.waitsToMinimizeStallingDuringStartup(
                isDirectLiveHLS: false, isLiveStream: false, isStartupFastStartActive: true, fallback: true))
    }
    func testDirectLiveHLSDefersInitialLiveEdgeSeekForBothFMP4AndTS() {
        XCTAssertTrue(LiveHLSFastStartPolicy.defersInitialLiveEdgeSeek(streamFormat: "ts"))
        XCTAssertTrue(LiveHLSFastStartPolicy.defersInitialLiveEdgeSeek(streamFormat: "HTTP_TS"))
        XCTAssertTrue(LiveHLSFastStartPolicy.defersInitialLiveEdgeSeek(streamFormat: "fmp4"))
        XCTAssertTrue(LiveHLSFastStartPolicy.defersInitialLiveEdgeSeek(streamFormat: nil))
    }
    func testSlowStartupRouteSwitchUsesEarlyConsistentThreshold() {
        XCTAssertEqual(LivePlaybackPolicy.slowStartupThresholdMilliseconds, 2_000)
        XCTAssertEqual(LivePlaybackPolicy.slowStartupRouteSwitchDelayMilliseconds, 2_000)
        XCTAssertEqual(LivePlaybackPolicy.stalledFMP4StartupRouteSwitchDelayMilliseconds, 2_400)
        XCTAssertEqual(LivePlaybackPolicy.defaultStartupWatchdogSeconds, 7.0)
    }
    func testLiveStartupAuxiliaryDefersUntilFirstFrameForAllLiveFormats() {
        XCTAssertTrue(LiveStartupAuxiliaryPolicy.defersUntilFirstFrame(streamFormat: "ts"))
        XCTAssertTrue(LiveStartupAuxiliaryPolicy.defersUntilFirstFrame(streamFormat: "fmp4"))
        XCTAssertTrue(LiveStartupAuxiliaryPolicy.defersUntilFirstFrame(streamFormat: nil))
    }
    func testLiveRoomUsesFullscreenOnlyForLandscapeLiveVideo() {
        XCTAssertTrue(
            LiveRoomVideoDetailLayoutPolicy.usesLandscapeFullscreen(isLandscape: true, videoAspectRatio: 16.0 / 9.0))
        XCTAssertFalse(
            LiveRoomVideoDetailLayoutPolicy.usesLandscapeFullscreen(isLandscape: false, videoAspectRatio: 16.0 / 9.0))
        XCTAssertFalse(
            LiveRoomVideoDetailLayoutPolicy.usesLandscapeFullscreen(isLandscape: true, videoAspectRatio: 9.0 / 16.0))
        XCTAssertFalse(
            LiveRoomVideoDetailLayoutPolicy.usesLandscapeFullscreen(isLandscape: true, videoAspectRatio: nil))
        XCTAssertTrue(LiveRoomVideoDetailLayoutPolicy.supportsLandscapeFullscreen(videoAspectRatio: 16.0 / 9.0))
        XCTAssertFalse(LiveRoomVideoDetailLayoutPolicy.supportsLandscapeFullscreen(videoAspectRatio: 9.0 / 16.0))
    }
    func testLiveRoomFullscreenModeFollowsTheActualVideoDirection() {
        XCTAssertEqual(LiveRoomVideoDetailLayoutPolicy.fullscreenMode(videoAspectRatio: 16.0 / 9.0), .landscape)
        XCTAssertEqual(LiveRoomVideoDetailLayoutPolicy.fullscreenMode(videoAspectRatio: 9.0 / 16.0), .portrait)
        XCTAssertEqual(LiveRoomVideoDetailLayoutPolicy.fullscreenMode(videoAspectRatio: 1.0), .unavailable)
        XCTAssertEqual(LiveRoomVideoDetailLayoutPolicy.fullscreenMode(videoAspectRatio: nil), .unavailable)
        XCTAssertTrue(LiveRoomVideoDetailLayoutPolicy.supportsPortraitFullscreen(videoAspectRatio: 9.0 / 16.0))
        XCTAssertFalse(LiveRoomVideoDetailLayoutPolicy.supportsPortraitFullscreen(videoAspectRatio: 16.0 / 9.0))
    }
    func testLiveRoomAutomaticallyEntersFullscreenOnlyForTheFirstPortraitSource() {
        var portraitRoom = LiveRoomInitialFullscreenPolicy()
        XCTAssertFalse(portraitRoom.shouldEnterPortraitFullscreen(videoAspectRatio: nil))
        XCTAssertFalse(portraitRoom.shouldEnterPortraitFullscreen(videoAspectRatio: 9.0 / 16.0))
        XCTAssertFalse(portraitRoom.shouldEnterPortraitFullscreen(videoAspectRatio: 9.0 / 16.0))
        var landscapeRoom = LiveRoomInitialFullscreenPolicy()
        XCTAssertFalse(landscapeRoom.shouldEnterPortraitFullscreen(videoAspectRatio: 16.0 / 9.0))
        XCTAssertFalse(landscapeRoom.shouldEnterPortraitFullscreen(videoAspectRatio: 9.0 / 16.0))
    }
    func testSimpleLiveLayoutReservesDetailAndSafeAreaBeforeSizingPlayer() {
        let tallPlayerHeight = LiveRoomSimpleLiveLayoutPolicy.playerHeight(
            containerSize: CGSize(width: 420, height: 912), safeAreaTop: 59, safeAreaBottom: 34,
            videoAspectRatio: 9.0 / 16.0)
        XCTAssertEqual(tallPlayerHeight, 533)
        XCTAssertLessThanOrEqual(tallPlayerHeight + 59 + 34 + LiveRoomSimpleLiveLayoutPolicy.minimumDetailHeight, 912)
        let compactPlayerHeight = LiveRoomSimpleLiveLayoutPolicy.playerHeight(
            containerSize: CGSize(width: 375, height: 667), safeAreaTop: 47, safeAreaBottom: 34,
            videoAspectRatio: 9.0 / 16.0)
        XCTAssertEqual(compactPlayerHeight, 300)
    }
    func testRotationSurfaceStabilityPolicyHidesChatHostForTheWholeTransition() {
        let policy = LiveRotationSurfaceStabilityPolicy()
        XCTAssertTrue(policy.hidesContentHost(duringTransitionToLandscape: true))
        XCTAssertTrue(policy.hidesContentHost(duringTransitionToLandscape: false))
        XCTAssertFalse(policy.allowsContentHostInteraction(duringTransitionToLandscape: false))
        XCTAssertTrue(policy.retainsChromeTree())
    }
    func testRotationSurfaceAlignmentStateRecordsTransitionAndPresentationSize() {
        let state = LiveRotationSurfaceAlignmentState()
        state.setBareSurfaceTransitionActive(true)
        state.recordOverlayDeferred()
        state.recordChatDeferred()
        state.setBareSurfaceTransitionActive(false)
        state.recordOverlayFlush()
        state.recordChatFlush()
        state.updatePresentationSize(CGSize(width: 1080, height: 1920))
        let snapshot = state.snapshot
        XCTAssertFalse(snapshot.isBareSurfaceTransitionActive)
        XCTAssertEqual(snapshot.rotationTransitionCount, 1)
        XCTAssertEqual(snapshot.overlayDeferredCount, 1)
        XCTAssertEqual(snapshot.overlayFlushCount, 1)
        XCTAssertEqual(snapshot.chatDeferredCount, 1)
        XCTAssertEqual(snapshot.chatFlushCount, 1)
        XCTAssertEqual(snapshot.presentationSizeText, "1080x1920")
        XCTAssertEqual(snapshot.videoAspectRatio ?? 0, 0.5625, accuracy: 0.0001)
    }
    func testAdaptiveStartupMovesRecentlyFailedEquivalentHostBehindHealthyHost() {
        let memory = LiveStreamStartupHealthMemory()
        let failed = makeCandidate(host: "slow.example.com")
        let healthy = makeCandidate(host: "fast.example.com")
        memory.recordStartupFailure(for: failed)
        let ordered = memory.orderedStartupCandidates([failed, healthy])
        XCTAssertEqual(ordered.map { $0.url.host }, ["fast.example.com", "slow.example.com"])
    }
    func testAdaptiveStartupKeepsOriginalOrderAfterHostRecovers() {
        let memory = LiveStreamStartupHealthMemory()
        let recovered = makeCandidate(host: "recovered.example.com")
        let healthy = makeCandidate(host: "fast.example.com")
        memory.recordStartupFailure(for: recovered)
        memory.recordStartupSuccess(for: recovered)
        let ordered = memory.orderedStartupCandidates([recovered, healthy])
        XCTAssertEqual(ordered.map { $0.url.host }, ["recovered.example.com", "fast.example.com"])
    }
    func testAdaptiveStartupReordersOnlyTheMatchingStreamProfile() {
        let memory = LiveStreamStartupHealthMemory()
        let otherProfile = makeCandidate(host: "other.example.com", quality: 400)
        let failed = makeCandidate(host: "slow.example.com")
        let healthy = makeCandidate(host: "fast.example.com")
        memory.recordStartupFailure(for: failed)
        let ordered = memory.orderedStartupCandidates([otherProfile, failed, healthy])
        XCTAssertEqual(ordered.map { $0.url.host }, ["other.example.com", "fast.example.com", "slow.example.com"])
    }
    func testAdaptiveStartupMovesRecentlySlowEquivalentHostBehindHealthyHost() {
        let memory = LiveStreamStartupHealthMemory()
        let slow = makeCandidate(host: "slow.example.com")
        let healthy = makeCandidate(host: "fast.example.com")
        memory.recordStartupResult(for: slow, firstFrameMilliseconds: 7_200)
        let ordered = memory.orderedStartupCandidates([slow, healthy])
        XCTAssertEqual(ordered.map { $0.url.host }, ["fast.example.com", "slow.example.com"])
        XCTAssertEqual(memory.snapshot(for: slow)?.slowStartCount, 1)
        XCTAssertEqual(memory.snapshot(for: slow)?.recentFirstFrameMilliseconds, 7_200)
    }
    func testSlowStartupRouteSwitchUsesDistinctEquivalentTSHost() {
        let primary = makeCandidate(host: "slow.example.com", format: "ts")
        let fallback = makeCandidate(host: "fast.example.com", format: "ts")
        let plan = LiveSlowStartupRouteSwitchPlan.make(candidates: [primary, fallback], primaryIndex: 0)
        XCTAssertEqual(
            plan, LiveSlowStartupRouteSwitchPlan(primaryIndex: 0, fallbackIndex: 1, requiresNoMediaProgress: false))
    }
    func testSlowStartupRouteSwitchFindsEquivalentFMP4OnADistinctHostAndAllowsSwitchWithoutBufferedMedia() throws {
        let primary = makeCandidate(host: "primary.example.com", format: "fmp4")
        let differentQuality = makeCandidate(host: "other.example.com", quality: 400, format: "fmp4")
        let differentFormat = makeCandidate(host: "ts.example.com", format: "ts")
        let fallback = makeCandidate(host: "fallback.example.com", format: "fmp4")
        let backup = makeCandidate(host: "backup.example.com", format: "fmp4")
        let plan = try XCTUnwrap(
            LiveSlowStartupRouteSwitchPlan.make(candidates: [primary, differentQuality, differentFormat, fallback, backup], primaryIndex: 0))
        XCTAssertEqual(plan.fallbackIndex, 3)
        XCTAssertEqual(plan.delayMilliseconds, 2_400)
        // Receiving manifest bytes alone (hasReceivedBytes == true) with no buffered media must still switch.
        XCTAssertTrue(plan.canSwitch(hasReadyItem: false, hasBufferedMedia: false, hasReceivedBytes: false))
        XCTAssertTrue(plan.canSwitch(hasReadyItem: false, hasBufferedMedia: false, hasReceivedBytes: true))
        XCTAssertTrue(plan.canSwitch(hasReadyItem: true, hasBufferedMedia: false, hasReceivedBytes: true))
        XCTAssertFalse(plan.canSwitch(hasReadyItem: true, hasBufferedMedia: true, hasReceivedBytes: true))
        // Excluded hosts prevent ping-ponging back to already-tried slow hosts across multiple hops.
        let secondHop = try XCTUnwrap(
            LiveSlowStartupRouteSwitchPlan.make(
                candidates: [primary, fallback, backup], primaryIndex: 1, excludedHosts: ["primary.example.com"]))
        XCTAssertEqual(secondHop.fallbackIndex, 2)
        XCTAssertNil(
            LiveSlowStartupRouteSwitchPlan.make(
                candidates: [primary, fallback], primaryIndex: 1, excludedHosts: ["primary.example.com"]))
    }
    func testFastProberPromotesFastestValidHLSHostAndMarksDeadNodeFailed() async {
        let dead = makeCandidate(host: "dead.example.com", format: "fmp4")
        let fast = makeCandidate(host: "fast.example.com", format: "fmp4")
        let slow = makeCandidate(host: "slow.example.com", format: "fmp4")
        LiveFastProbeStubURLProtocol.handler = { request in
            let url = request.url!
            let host = url.host ?? ""
            if host == "dead.example.com" {
                let response = HTTPURLResponse(url: url, statusCode: 502, httpVersion: nil, headerFields: nil)!
                return (response, Data("bad gateway".utf8), 0)
            }
            if host == "fast.example.com" {
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (response, Data("#EXTM3U\n#EXT-X-VERSION:7\n".utf8), 15)
            }
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data("#EXTM3U\n#EXT-X-VERSION:7\n".utf8), 800)
        }
        defer { LiveFastProbeStubURLProtocol.handler = nil }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LiveFastProbeStubURLProtocol.self]
        let session = URLSession(configuration: config)

        let outcome = await LiveStreamCandidateFastProber.selectFastestCandidates(
            [dead, slow, fast], headers: ["Referer": "https://live.bilibili.com/1"], session: session,
            budgetNanoseconds: 500_000_000, requestTimeout: 1.0)
        XCTAssertEqual(outcome.winnerHost, "fast.example.com")
        XCTAssertEqual(outcome.probedCount, 3)
        XCTAssertEqual(outcome.candidates.first?.url.host, "fast.example.com")
        XCTAssertEqual(outcome.candidates.last?.url.host, "dead.example.com")
        XCTAssertEqual(outcome.failedCandidates.map(\.url.host), ["dead.example.com"])
        XCTAssertEqual(outcome.winnerPlaylist?.requestedURL, fast.url)
        XCTAssertEqual(outcome.winnerPlaylist?.playlistText.contains("#EXTM3U"), true)
    }
    func testLiveRoomPreloadCenterBuildsWarmStartupAndPrewarmsInitAndThreeSegments() async throws {
        LiveRoomPreloadCenter.shared.reset()
        LiveStreamStartupHealthMemory.shared.reset()
        defer {
            LiveRoomPreloadCenter.shared.reset()
            LiveStreamStartupHealthMemory.shared.reset()
            LiveFastProbeStubURLProtocol.handler = nil
        }
        let lock = NSLock()
        var fetchedPaths: [String] = []
        let m3u8 = """
            #EXTM3U
            #EXT-X-VERSION:7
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
        LiveFastProbeStubURLProtocol.handler = { request in
            let url = request.url!
            lock.withLock { fetchedPaths.append(url.path) }
            if url.path.contains("getRoomPlayInfo") {
                let body = """
                    {"code":0,"data":{"playurl_info":{"playurl":{"g_qn_desc":[{"qn":400,"desc":"蓝光"}],"stream":[{"protocol_name":"http_hls","format":[{"format_name":"fmp4","codec":[{"codec_name":"avc","current_qn":400,"accept_qn":[400],"base_url":"/live/index.m3u8","url_info":[{"host":"https://warm-live.example.com","extra":"?n=1"},{"host":"https://slow-live.example.com","extra":"?n=2"}]}]}]}]}}}}
                    """
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8), 5)
            }
            if url.path.hasSuffix(".m3u8") {
                let delay: UInt64 = url.host == "warm-live.example.com" ? 5 : 400
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(m3u8.utf8), delay)
            }
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("bytes".utf8), 5)
        }
        let defaultsName = "LiveWarmPreloadTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LiveFastProbeStubURLProtocol.self]
        let api = BiliAPIClient(
            session: URLSession(configuration: config),
            sessionStore: SessionStore(keychain: KeychainStore.inMemory(service: defaultsName)),
            libraryStore: LibraryStore(userDefaults: defaults),
            homeRecommendDiagnosticsStore: .shared)

        LiveRoomPreloadCenter.shared.beginPreload(roomID: 97531, quality: 400, api: api)
        let claimed = try await LiveRoomPreloadCenter.shared.claimOrFetch(roomID: 97531, quality: 400, api: api)
        XCTAssertNotNil(claimed.warmStartup)
        XCTAssertEqual(claimed.warmStartup?.playlist.requestedURL.host, "warm-live.example.com")
        try await Task.sleep(for: .milliseconds(80))
        let paths = lock.withLock { fetchedPaths }
        XCTAssertTrue(paths.contains("/live/init.mp4"))
        XCTAssertTrue(paths.contains("/live/seg2.m4s"))
        XCTAssertTrue(paths.contains("/live/seg3.m4s"))
        XCTAssertTrue(paths.contains("/live/seg4.m4s"))
        XCTAssertFalse(paths.contains("/live/seg1.m4s"))
    }
    func testLiveRoomPreloadCenterDeduplicatesFetchAndPromotesFastestNode() async throws {
        LiveRoomPreloadCenter.shared.reset()
        LiveStreamStartupHealthMemory.shared.reset()
        defer {
            LiveRoomPreloadCenter.shared.reset()
            LiveStreamStartupHealthMemory.shared.reset()
            LiveFastProbeStubURLProtocol.handler = nil
        }
        let lock = NSLock()
        var playInfoRequestCount = 0
        LiveFastProbeStubURLProtocol.handler = { request in
            let url = request.url!
            if url.path.contains("getRoomPlayInfo") {
                lock.withLock { playInfoRequestCount += 1 }
                let body = """
                    {"code":0,"data":{"playurl_info":{"playurl":{"g_qn_desc":[{"qn":400,"desc":"蓝光"}],"stream":[{"protocol_name":"http_hls","format":[{"format_name":"fmp4","codec":[{"codec_name":"avc","current_qn":400,"accept_qn":[400],"base_url":"/live.m3u8","url_info":[{"host":"https://dead-cdn.example.com","extra":"?n=1"},{"host":"https://fast-cdn.example.com","extra":"?n=2"}]}]}]}]}}}}
                    """
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (response, Data(body.utf8), 10)
            }
            if url.host == "dead-cdn.example.com" {
                let response = HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil)!
                return (response, Data("denied".utf8), 0)
            }
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data("#EXTM3U\n#EXT-X-VERSION:7\n".utf8), 15)
        }
        let defaultsName = "LivePreloadCenterTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LiveFastProbeStubURLProtocol.self]
        let session = URLSession(configuration: config)
        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: defaultsName))
        let api = BiliAPIClient(
            session: session, sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared)

        LiveRoomPreloadCenter.shared.beginPreload(roomID: 24680, quality: 400, api: api)
        LiveRoomPreloadCenter.shared.beginPreload(roomID: 24680, quality: 400, api: api)
        let claimed = try await LiveRoomPreloadCenter.shared.claimOrFetch(roomID: 24680, quality: 400, api: api)
        XCTAssertEqual(claimed.probedWinnerHost, "fast-cdn.example.com")
        XCTAssertEqual(claimed.candidates.first?.url.host, "fast-cdn.example.com")
        XCTAssertTrue(LiveStreamStartupHealthMemory.shared.hasRecentFailure(for: claimed.candidates.last!))
        let countAfterClaim = lock.withLock { playInfoRequestCount }
        XCTAssertLessThanOrEqual(countAfterClaim, 2, "Preload deduplicates room open instead of doubling API traffic")

        _ = try await LiveRoomPreloadCenter.shared.claimOrFetch(
            roomID: 24680, quality: 400, api: api, ignoreCache: true)
        XCTAssertGreaterThan(lock.withLock { playInfoRequestCount }, countAfterClaim)
    }
    private func makeCandidate(host: String, quality: Int = 10000, format: String = "fmp4") -> LiveStreamURLCandidate {
        LiveStreamURLCandidate(
            url: URL(string: "https://\(host)/live-bvc/123/live.m3u8")!, protocolName: "http_hls", formatName: format,
            codecName: "avc", currentQN: quality, qualityTitle: "原画", source: "v2")
    }
}

private final class LiveFastProbeStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data, UInt64))?
    private var delayedTask: Task<Void, Never>?
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data, delayMs) = try handler(request)
            if delayMs == 0 {
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            delayedTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(delayMs)))
                guard let self, !Task.isCancelled else { return }
                self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                self.client?.urlProtocol(self, didLoad: data)
                self.client?.urlProtocolDidFinishLoading(self)
            }
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {
        delayedTask?.cancel()
        delayedTask = nil
    }
}
