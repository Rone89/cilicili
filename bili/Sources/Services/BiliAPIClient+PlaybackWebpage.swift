import Foundation
import OSLog
import QuartzCore

actor PiliPlusWebpageHedgeDelayGate {
    private var triggered = false
    private var cancelled = false
    private var continuation: CheckedContinuation<Void, Error>?
    private var timerTask: Task<Void, Never>?
    func wait(nanoseconds: UInt64) async throws {
        guard nanoseconds > 0 else { return }
        try Task.checkCancellation()
        if triggered { return }
        if cancelled { throw CancellationError() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                if triggered {
                    cont.resume()
                    return
                }
                if cancelled || Task.isCancelled {
                    cont.resume(throwing: CancellationError())
                    return
                }
                continuation = cont
                timerTask = Task.detached(priority: .userInitiated) { [weak self] in
                    try? await Task.sleep(nanoseconds: nanoseconds)
                    await self?.trigger()
                }
            }
        } onCancel: {
            Task { await self.cancel() }
        }
    }
    func trigger() {
        guard !triggered else { return }
        triggered = true
        timerTask?.cancel()
        timerTask = nil
        let pending = continuation
        continuation = nil
        pending?.resume()
    }
    private func cancel() {
        guard !cancelled else { return }
        cancelled = true
        timerTask?.cancel()
        timerTask = nil
        let pending = continuation
        continuation = nil
        pending?.resume(throwing: CancellationError())
    }
}

nonisolated struct PiliPlusWebpageHedge: Sendable {
    let scheduledAt: CFTimeInterval
    let delayNanoseconds: UInt64
    let delayGate: PiliPlusWebpageHedgeDelayGate
    let task: Task<PlayURLData, Error>
    func triggerImmediately() async { await delayGate.trigger() }
}

extension BiliAPIClient {
    // MARK: - Webpage PlayInfo & Hedge
    func fetchWebPagePlayURL(bvid: String, cid: Int, page: Int? = nil, preferredQuality: Int? = nil) async throws
        -> PlayURLData {
        let stageStart = CACurrentMediaTime()
        let referer = "https://www.bilibili.com/video/\(bvid)"
        let snapshot = requestSnapshot(purpose: .playback)
        let requestedQuality = preferredQuality ?? snapshot.effectivePreferredVideoQuality ?? 112
        let data = try await runCachedPlayURLStage(
            "webpagePlayInfo", bvid: bvid, cid: cid, qn: requestedQuality,
            cookieMode: "auth-webpage-\(snapshot.playbackStreamSourcePreference.cachePlatform)",
            credentialVersion: snapshot.playbackCredentialVersion, start: stageStart
        ) { [self] in
            try await fetchWebPagePlayInfo(
                bvid: bvid, page: page, referer: referer, cookieHeader: snapshot.cookieHeader)
        }
        logPlayURLStage("webpagePlayInfo", bvid: bvid, cid: cid, start: stageStart, data: data)
        return await applyingConfiguredHistoryAccount(to: data, playbackUserMID: snapshot.currentUserMID)
    }
    func fetchWebPagePlayInfo(bvid: String, page: Int?, referer: String, cookieHeader: String?) async throws
        -> PlayURLData {
        let canonicalID = BiliVideoID.canonicalPlayableID(bvid)
        guard var components = URLComponents(string: "https://www.bilibili.com/video/\(canonicalID)/") else {
            throw BiliAPIError.invalidURL
        }
        if let page, page > 1 { components.queryItems = [URLQueryItem(name: "p", value: String(page))] }
        guard let url = components.url else { throw BiliAPIError.invalidURL }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        let resolvedCookieHeader: String
        if let cookieHeader {
            resolvedCookieHeader = cookieHeader
        } else { resolvedCookieHeader = await transportRequestContext().cookieHeader }
        for header in BiliURLSessionFactory.apiHeaders(
            referer: referer, userAgent: Self.webUserAgent, cookieHeader: resolvedCookieHeader) {
            request.setValue(header.value, forHTTPHeaderField: header.key)
        }
        func extractPlayInfo(from data: Data) throws -> String {
            guard !data.isEmpty else { throw BiliAPIError.emptyData }
            guard let html = String(data: data, encoding: .utf8),
                let extractedJSON = Self.extractWebPagePlayInfoJSON(from: html)
            else { throw BiliAPIError.missingPayload }
            return extractedJSON
        }
        let json: String
        if PiliPlusStylePlayURLSelectionExperiment.stored() {
            let streamStart = CACurrentMediaTime()
            do {
                let result = try await webPagePlayInfoStreamFetch(request, URLSessionTask.highPriority)
                if let extractedJSON = result.json {
                    json = extractedJSON
                    await recordStartupSchedulerMessage(
                        Self.piliPlusWebpageStreamDiagnosticMessage(
                            mode: "incremental", receivedBytes: result.receivedByteCount,
                            expectedBytes: result.expectedByteCount,
                            elapsedMilliseconds: Double(result.elapsedMilliseconds)), bvid: bvid)
                } else if let data = result.fullPageData, !data.isEmpty,
                    let extractedJSON = try? extractPlayInfo(from: data) {
                    json = extractedJSON
                    await recordStartupSchedulerMessage(
                        Self.piliPlusWebpageStreamDiagnosticMessage(
                            mode: "completedPage", receivedBytes: result.receivedByteCount,
                            expectedBytes: result.expectedByteCount,
                            elapsedMilliseconds: Double(result.elapsedMilliseconds)), bvid: bvid)
                } else { throw result.receivedByteCount == 0 ? BiliAPIError.emptyData : BiliAPIError.missingPayload }
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    throw error
                }
                let fallbackReason =
                    (error as? URLError).map { "network.\($0.code.rawValue)" }
                    ?? Self.startupWBIHealthFailureReason(for: error) ?? String(describing: type(of: error))
                let (data, response) = try await data(for: request, priority: URLSessionTask.highPriority)
                json = try extractPlayInfo(from: data)
                await recordStartupSchedulerMessage(
                    Self.piliPlusWebpageStreamDiagnosticMessage(
                        mode: "fullPageFallback", receivedBytes: data.count,
                        expectedBytes: response.expectedContentLength > 0 ? response.expectedContentLength : nil,
                        elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: streamStart),
                        fallbackReason: fallbackReason), bvid: bvid)
            }
        } else {
            json = try extractPlayInfo(from: try await data(for: request, priority: URLSessionTask.highPriority).0)
        }
        let response: BiliResponse<PlayURLData> = try await Self.decode(
            Data(json.utf8), priority: URLSessionTask.highPriority)
        return try requirePlayURLData(response, requirePlayablePayload: true)
    }
    func fetchAnonymousPlayURLMetadata(bvid: String, cid: Int, referer: String, query: [String: String],
        streamSource: PlaybackStreamSourcePreference) async throws -> PlayURLData {
        let response: BiliResponse<PlayURLData> = try await get(
            base: baseURL, path: "/x/player/playurl", query: query, referer: referer,
            userAgent: userAgent(for: streamSource), cookieHeader: await anonymousCookieHeader(purpose: .playback),
            cachePolicy: .reloadIgnoringLocalCacheData)
        return try requirePlayURLData(response)
    }
    private static func extractWebPagePlayInfoJSON(from html: String) -> String? {
        for marker in BiliWebPagePlayInfoStreamParser.markerStrings {
            if let range = html.range(of: marker), let json = extractBalancedJSONObject(from: html[range.upperBound...])
            { return json }
        }
        return nil
    }
    func makePiliPlusWebpageHedge(bvid: String, page: Int?, delayNanoseconds: UInt64) -> PiliPlusWebpageHedge {
        let scheduledAt = CACurrentMediaTime()
        let delayMilliseconds = Double(delayNanoseconds) / 1_000_000
        let delayGate = PiliPlusWebpageHedgeDelayGate()
        let task = Task<PlayURLData, Error>(priority: .userInitiated) { [self] in
            if delayNanoseconds > 0 {
                do { try await delayGate.wait(nanoseconds: delayNanoseconds) } catch {
                    await recordStartupSchedulerMessage(
                        Self.piliPlusWebpageHedgeDiagnosticMessage(
                            event: "webpageHedgeCancelled", delayMilliseconds: delayMilliseconds,
                            elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: scheduledAt),
                            phase: "beforeStart"), bvid: bvid)
                    throw error
                }
            }
            let requestStart = CACurrentMediaTime()
            await recordStartupSchedulerMessage(
                Self.piliPlusWebpageHedgeDiagnosticMessage(
                    event: "webpageHedgeStart", delayMilliseconds: delayMilliseconds,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: scheduledAt)), bvid: bvid)
            do {
                try Task.checkCancellation()
                let snapshot = requestSnapshot(purpose: .playback)
                let canonicalID = BiliVideoID.canonicalPlayableID(bvid)
                let raw = try await fetchWebPagePlayInfo(bvid: canonicalID, page: page,
                    referer: "https://www.bilibili.com/video/\(canonicalID)", cookieHeader: snapshot.cookieHeader)
                let data = await applyingConfiguredHistoryAccount(to: raw, playbackUserMID: snapshot.currentUserMID)
                await recordStartupSchedulerMessage(
                    Self.piliPlusWebpageHedgeDiagnosticMessage(
                        event: "webpageHedgeReady", delayMilliseconds: delayMilliseconds,
                        elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: scheduledAt)), bvid: bvid)
                return data
            } catch {
                let isCancellation =
                    Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
                await recordStartupSchedulerMessage(
                    Self.piliPlusWebpageHedgeDiagnosticMessage(
                        event: isCancellation ? "webpageHedgeCancelled" : "webpageHedgeFailed",
                        delayMilliseconds: delayMilliseconds,
                        elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: scheduledAt),
                        phase: isCancellation ? "inFlight" : "request",
                        requestElapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: requestStart)),
                    bvid: bvid)
                throw error
            }
        }
        return PiliPlusWebpageHedge(
            scheduledAt: scheduledAt, delayNanoseconds: delayNanoseconds, delayGate: delayGate, task: task)
    }
    func fetchPiliPlusStyleStartupFallbackPlayURL(bvid: String, cid: Int, page: Int?, requestedQuality: Int,
        webpageHedge: PiliPlusWebpageHedge? = nil) async throws -> PlayURLData {
        _ = cid
        let hedge = webpageHedge ?? makePiliPlusWebpageHedge(bvid: bvid, page: page, delayNanoseconds: 0)
        await hedge.triggerImmediately()
        let webpageStart = hedge.scheduledAt
        let webpageTask = hedge.task
        defer { webpageTask.cancel() }
        do {
            let webpageData = try await Self.awaitSharedTask(webpageTask)
            await recordStartupSchedulerMessage(
                Self.piliPlusWebpageHedgeDiagnosticMessage(
                    event: "webpageHedgeWon", delayMilliseconds: Double(hedge.delayNanoseconds) / 1_000_000,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: webpageStart)), bvid: bvid)
            let elapsed = PlayerMetricsLog.elapsedMilliseconds(since: webpageStart)
            await recordStartupSchedulerMessage(
                Self.piliPlusStartupFallbackDiagnosticMessage(
                    result: "success", route: "webpage", requestedQuality: requestedQuality,
                    selectedQuality: Self.startupCandidateQuality(in: webpageData, requestedQuality: requestedQuality),
                    legacyResult: "skipped", legacyElapsedMilliseconds: nil, webpageElapsedMilliseconds: elapsed,
                    totalElapsedMilliseconds: elapsed), bvid: bvid)
            return webpageData
        } catch {
            guard !Task.isCancelled else { throw error }
            let elapsed = PlayerMetricsLog.elapsedMilliseconds(since: webpageStart)
            await recordStartupSchedulerMessage(
                Self.piliPlusStartupFallbackDiagnosticMessage(
                    result: "failure", route: "webpage", requestedQuality: requestedQuality, selectedQuality: nil,
                    legacyResult: "skipped", legacyElapsedMilliseconds: nil, webpageElapsedMilliseconds: elapsed,
                    totalElapsedMilliseconds: elapsed, webpageError: error), bvid: bvid)
            throw error
        }
    }
    nonisolated static func piliPlusWebpageHedgeDiagnosticMessage(
        event: String, delayMilliseconds: Double, elapsedMilliseconds: Double, phase: String? = nil,
        requestElapsedMilliseconds: Double? = nil) -> String {
        var parts = ["piliPlusWebpageHedge", "event=\(event)",
            "strategy=\(PiliPlusStylePlayURLSelectionExperiment.currentStrategyKey)",
            "delay=\(Int(delayMilliseconds.rounded()))ms", "elapsed=\(Int(elapsedMilliseconds.rounded()))ms"]
        if let phase { parts.append("phase=\(phase)") }
        if let requestElapsedMilliseconds { parts.append("request=\(Int(requestElapsedMilliseconds.rounded()))ms") }
        return parts.joined(separator: " ")
    }
    nonisolated static func piliPlusWebpageStreamDiagnosticMessage(
        mode: String, receivedBytes: Int, expectedBytes: Int64?, elapsedMilliseconds: Double,
        fallbackReason: String? = nil) -> String {
        var parts = ["piliPlusWebpageStream", "mode=\(mode)",
            "strategy=\(PiliPlusStylePlayURLSelectionExperiment.currentStrategyKey)", "received=\(receivedBytes)",
            "expected=\(expectedBytes.map(String.init) ?? "-")", "elapsed=\(Int(elapsedMilliseconds.rounded()))ms"]
        if let expectedBytes, expectedBytes > Int64(receivedBytes) {
            parts.append("saved=\(expectedBytes - Int64(receivedBytes))")
        }
        if let fallbackReason { parts.append("fallbackReason=\(fallbackReason)") }
        return parts.joined(separator: " ")
    }
}
