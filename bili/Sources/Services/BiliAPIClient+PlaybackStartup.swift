import Foundation
import OSLog
import QuartzCore

nonisolated private struct PiliPlusWBIQualityAttempt: Sendable {
    let queryQuality: Int
    let selectedQuality: Int?
    let data: PlayURLData?
    let elapsedMilliseconds: Double
    let selectionElapsedMilliseconds: Double?
    let responseDiagnostic: String?
    let error: Error?
    var isSuccessful: Bool { error == nil && data != nil && selectedQuality != nil }
}

private struct StartupPlayURLAttempt: Sendable {
    let stage: String
    let route: StartupPlayURLRoute?
    let elapsedMilliseconds: Int?
    let data: PlayURLData?
    let error: Error?
    let isAuthoritativePlayURLSource: Bool
}

struct StartupPlayURLRaceResult: Sendable {
    let data: PlayURLData
    let isVerifiedUnavailablePreferredFallback: Bool
}

nonisolated struct StartupPlayURLFallbackSelection {
    let requestedQuality: Int
    private(set) var best: StartupPlayURLRaceResult?
    private var bestQuality: Int?
    private var routeQualities: [StartupPlayURLRoute: Int] = [:]

    init(requestedQuality: Int) {
        self.requestedQuality = requestedQuality
    }

    mutating func observe(_ result: StartupPlayURLRaceResult, route: StartupPlayURLRoute?) {
        guard let quality = BiliAPIClient.startupCandidateQuality(in: result.data, requestedQuality: requestedQuality)
        else { return }
        if let route { routeQualities[route] = max(routeQualities[route] ?? 0, quality) }
        if let bestQuality {
            if quality < bestQuality || (quality == bestQuality && !result.isVerifiedUnavailablePreferredFallback) {
                return
            }
        }
        best = result
        bestQuality = quality
    }

    var crossVerifiedFallback: StartupPlayURLRaceResult? {
        guard let wbi = routeQualities[.wbi], let web = routeQualities[.webpage], let best else { return nil }
        let ceiling = max(wbi, web)
        guard ceiling > 0, ceiling < requestedQuality, best.data.hasNonProgressivePlayableVariant else { return nil }
        return StartupPlayURLRaceResult(data: best.data.withVerifiedUnavailableAboveQuality(ceiling),
            isVerifiedUnavailablePreferredFallback: true)
    }
}

extension BiliAPIClient {
    // MARK: - Startup, PiliPlus Selection, Race & Webpage Hedge
    func fetchStartupPlayURL(bvid: String, cid: Int, page: Int? = nil, preferredQuality: Int? = nil,
        requestLease: StartupPlayURLRequestLease? = nil, requestSource: StartupPlayURLRequestSource = .preload
    ) async throws -> PlayURLData {
        let snapshot = requestSnapshot(purpose: .playback)
        let rawRequestedQuality =
            (preferredQuality ?? snapshot.effectivePreferredVideoQuality) ?? LibraryStore.defaultPreferredVideoQuality
        let requestedQuality = Self.effectivePlaybackRequestedQuality(
            requestedQuality: rawRequestedQuality, isLoggedIn: snapshot.isLoggedIn,
            anonymous1080PEnabled: snapshot.anonymous1080PEnabled)
        let key = PlayURLCacheKey(
            bvid: bvid, cid: cid, requestedQuality: requestedQuality, audioLanguage: "default", fnval: "4048",
            fnver: "0", platform: Self.playURLCachePlatform(
                snapshot.playbackStreamSourcePreference.cachePlatform, requestedQuality: requestedQuality,
                isStartup: true))
        let scope = PlayURLCacheLoginScope(isLoggedIn: snapshot.isLoggedIn, userMID: snapshot.currentUserMID,
            guestModeEnabled: snapshot.guestModeEnabled, credentialVersion: snapshot.playbackCredentialVersion,
            anonymous1080PEnabled: snapshot.anonymous1080PEnabled)
        if let cached = await playURLCache.value(for: key, scope: scope, requiredQuality: requestedQuality,
            allowsVerifiedLowerQualityFallback: PiliPlusStylePlayURLSelectionExperiment.stored()) {
            PlayerMetricsLog.logger.info(
                "playURLStartupMemoryCacheHit bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) qn=\(requestedQuality, privacy: .public)"
            )
            return await applyingConfiguredHistoryAccount(to: cached, playbackUserMID: snapshot.currentUserMID)
        }
        let data = try await fetchPlayURLWithPendingRequest(
            cacheKey: key, scope: scope, bvid: bvid, cid: cid, requestedQuality: requestedQuality, source: "startup",
            cachePlatform: snapshot.playbackStreamSourcePreference.cachePlatform, isStartup: true
        ) { [self] in
            try await fetchStartupPlayURLUncached(bvid: bvid, cid: cid, page: page, preferredQuality: preferredQuality,
                requestLease: requestLease, requestSource: requestSource,
                fallbackDeadlineExperimentEnabled: snapshot.playbackPlayableFallbackDeadlineExperimentEnabled)
        }
        return await applyingConfiguredHistoryAccount(to: data, playbackUserMID: snapshot.currentUserMID)
    }
    private func fetchStartupPlayURLUncached(bvid: String, cid: Int, page: Int? = nil, preferredQuality: Int? = nil,
        requestLease: StartupPlayURLRequestLease?, requestSource: StartupPlayURLRequestSource,
        fallbackDeadlineExperimentEnabled: Bool) async throws -> PlayURLData {
        let snapshot = requestSnapshot(purpose: .playback)
        let rawRequestedQuality =
            (preferredQuality ?? snapshot.effectivePreferredVideoQuality) ?? LibraryStore.defaultPreferredVideoQuality
        let requestedQuality = Self.effectivePlaybackRequestedQuality(
            requestedQuality: rawRequestedQuality, isLoggedIn: snapshot.isLoggedIn,
            anonymous1080PEnabled: snapshot.anonymous1080PEnabled)
        let requestStart = CACurrentMediaTime()
        var bestStartupData: PlayURLData?
        let raceStart = CACurrentMediaTime()
        let racedStartupResult: StartupPlayURLRaceResult?
        func recordPipeline(fullFallbackStart: CFTimeInterval?, fullFallbackStatus: String, selectedData: PlayURLData?,
            outcome: String, racedData: PlayURLData?) {
            let now = CACurrentMediaTime()
            let ms = { (s: CFTimeInterval, e: CFTimeInterval) in Int(((e - s) * 1_000).rounded()) }
            let raceMs = ms(raceStart, fullFallbackStart ?? now)
            let fallbackMs = fullFallbackStart.map { "\(ms($0, now))ms" } ?? "-"
            let raceQ =
                racedData.flatMap { Self.startupCandidateQuality(in: $0, requestedQuality: requestedQuality) }
                .map(String.init) ?? "-"
            let selectedQ =
                selectedData.flatMap { Self.startupCandidateQuality(in: $0, requestedQuality: requestedQuality) }
                .map(String.init) ?? "-"
            let budget = PlayableFallbackDeadlineExperiment.fullFallbackGraceNanoseconds / 1_000_000
            let msg =
                "playURLPipeline cid=\(cid) source=\(requestSource.rawValue) target=\(requestedQuality) race=\(raceMs)ms raceQ=\(raceQ) fullFallback=\(fallbackMs) fullFallbackResult=\(fullFallbackStatus) selected=\(selectedQ) outcome=\(outcome) fallbackDeadline=\(fallbackDeadlineExperimentEnabled ? "on" : "off") fallbackDeadlineBudget=\(budget)ms total=\(ms(requestStart, now))ms"
            Task(priority: .utility) { [self] in await recordStartupSchedulerMessage(msg, bvid: bvid) }
        }
        do {
            racedStartupResult = try await fetchRacedStartupPlayURL(
                bvid: bvid, cid: cid, page: page, requestedQuality: requestedQuality, requestLease: requestLease,
                requestSource: requestSource)
        } catch {
            let wasCancelled =
                Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
            recordPipeline(fullFallbackStart: nil, fullFallbackStatus: "notStarted", selectedData: nil,
                outcome: wasCancelled ? "raceCancelled" : "raceFailure", racedData: nil)
            throw error
        }
        if let racedStartupResult {
            let racedStartupData = racedStartupResult.data
            if racedStartupData.hasPlayableMediaQuality(requestedQuality) {
                recordPipeline(fullFallbackStart: nil, fullFallbackStatus: "notStarted",
                    selectedData: racedStartupData, outcome: "raceTarget", racedData: racedStartupData)
                return racedStartupData
            }
            if racedStartupResult.isVerifiedUnavailablePreferredFallback {
                recordPipeline(fullFallbackStart: nil, fullFallbackStatus: "notStarted",
                    selectedData: racedStartupData, outcome: "raceVerifiedFallback", racedData: racedStartupData)
                return racedStartupData
            }
            bestStartupData = preferredStartupCandidate(
                bestStartupData, racedStartupData, requestedQuality: requestedQuality)
        }
        let fullFallbackStart = CACurrentMediaTime()
        var fullFallbackStatus = "empty"
        do {
            let fullFallbackOperation: @Sendable () async throws -> PlayURLData = { [self] in
                try await fetchPlayURLUncached(
                    bvid: bvid, cid: cid, qn: requestedQuality, page: page, preferredQuality: requestedQuality)
            }
            let data: PlayURLData
            if PlayableFallbackDeadlineExperiment.allowsEarlyReturn(
                isEnabled: fallbackDeadlineExperimentEnabled, hasPlayableFallback: bestStartupData != nil) {
                guard
                    let completedData = try await PendingTaskDeadline.value(
                        within: PlayableFallbackDeadlineExperiment.fullFallbackGraceNanoseconds,
                        operation: fullFallbackOperation)
                else {
                    guard var bestStartupData else { throw BiliAPIError.emptyPlayURL }
                    if let ceiling = Self.startupCandidateQuality(in: bestStartupData, requestedQuality: requestedQuality),
                        ceiling < requestedQuality,
                        bestStartupData.hasNonProgressivePlayableVariant
                    {
                        bestStartupData = bestStartupData.withVerifiedUnavailableAboveQuality(ceiling)
                    }
                    recordPipeline(
                        fullFallbackStart: fullFallbackStart, fullFallbackStatus: "deadline",
                        selectedData: bestStartupData, outcome: "deadlineFallback", racedData: racedStartupResult?.data)
                    return bestStartupData
                }
                data = completedData
            } else { data = try await fullFallbackOperation() }
            fullFallbackStatus = "success"
            if data.hasPlayableMediaQuality(requestedQuality) {
                recordPipeline(fullFallbackStart: fullFallbackStart, fullFallbackStatus: fullFallbackStatus,
                    selectedData: data, outcome: "fullFallbackTarget", racedData: racedStartupResult?.data)
                return data
            }
            bestStartupData = preferredStartupCandidate(bestStartupData, data, requestedQuality: requestedQuality)
            logPreferredQualityMiss(
                stage: "startupFullFallback", bvid: bvid, cid: cid, requestedQuality: requestedQuality, data: data)
        } catch {
            guard !Task.isCancelled else {
                recordPipeline(fullFallbackStart: fullFallbackStart, fullFallbackStatus: "cancelled",
                    selectedData: bestStartupData, outcome: "fullFallbackCancelled",
                    racedData: racedStartupResult?.data)
                throw error
            }
            fullFallbackStatus = "failure"
            logPlayURLStage("startupFullFallback", bvid: bvid, cid: cid, start: requestStart, error: error)
        }
        guard var bestStartupData else {
            recordPipeline(fullFallbackStart: fullFallbackStart, fullFallbackStatus: fullFallbackStatus,
                selectedData: nil, outcome: "empty", racedData: racedStartupResult?.data)
            throw BiliAPIError.emptyPlayURL
        }
        if let ceiling = Self.startupCandidateQuality(in: bestStartupData, requestedQuality: requestedQuality),
            ceiling < requestedQuality,
            bestStartupData.hasNonProgressivePlayableVariant
        {
            bestStartupData = bestStartupData.withVerifiedUnavailableAboveQuality(ceiling)
        }
        recordPipeline(fullFallbackStart: fullFallbackStart, fullFallbackStatus: fullFallbackStatus,
            selectedData: bestStartupData, outcome: "bestFallback", racedData: racedStartupResult?.data)
        return bestStartupData
    }
    nonisolated static func startupWBIHealthFailureReason(for error: Error) -> String? {
        guard !(error is CancellationError), (error as? URLError)?.code != .cancelled,
            !(error is TargetQualityUnavailableError)
        else { return nil }
        if let urlError = error as? URLError { return "network.\(urlError.code.rawValue)" }
        guard let apiError = error as? BiliAPIError else { return "unknown" }
        switch apiError {
        case .unsupportedHardwarePlayback, .emptyPlayURL: return nil
        case .invalidURL: return "invalidURL"
        case .emptyData: return "emptyData"
        case .api(let code, _): return "api.\(code)"
        case .missingPayload: return "missingPayload"
        case .missingSESSDATA: return "missingSESSDATA"
        case .missingCSRF: return "missingCSRF"
        }
    }
    func fetchWBIStartupPlayURL(bvid: String, cid: Int, keys: WBIKeys, preferredQuality: Int?) async throws
        -> PlayURLData {
        let stageStart = CACurrentMediaTime()
        let referer = "https://www.bilibili.com/video/\(bvid)"
        let snapshot = requestSnapshot(purpose: .playback)
        let rawRequestedQuality = preferredQuality ?? snapshot.effectivePreferredVideoQuality ?? 112
        let requestedQuality = Self.effectivePlaybackRequestedQuality(
            requestedQuality: rawRequestedQuality, isLoggedIn: snapshot.isLoggedIn,
            anonymous1080PEnabled: snapshot.anonymous1080PEnabled)
        let primaryTryLook = Self.shouldUseTryLook(
            isLoggedIn: snapshot.isLoggedIn, anonymous1080PEnabled: snapshot.anonymous1080PEnabled)
        let anonymousTryLook = snapshot.anonymous1080PEnabled
        let streamSource = snapshot.playbackStreamSourcePreference
        let authCookie = snapshot.cookieHeader
        let anonCookie = snapshot.anonymousCookieHeader
        let primaryOrder = PlayURLCodecPreference.primaryPlaybackOrder(requestedQuality: requestedQuality)
        func runStage(_ stage: String, keys: WBIKeys, cookie: String, modePrefix: String,
            codecs: [PlayURLCodecPreference], tryLook: Bool) async throws -> PlayURLData {
            let data = try await fetchWBIPlayURLWithCodecFallbacks(
                bvid: bvid, cid: cid, requestedQuality: requestedQuality, keys: keys, referer: referer,
                cookieHeader: cookie, stagePrefix: stage,
                cookieModePrefix: "\(modePrefix)-\(streamSource.cachePlatform)-tl\(tryLook ? 1 : 0)",
                credentialVersion: snapshot.playbackCredentialVersion, streamSource: streamSource,
                priority: URLSessionTask.highPriority, codecPreferences: codecs, tryLook: tryLook)
            logPlayURLStage(stage, bvid: bvid, cid: cid, start: stageStart, data: data)
            return data
        }
        var lastError: Error?
        do {
            return try await runStage(
                "startupWBI", keys: keys, cookie: authCookie, modePrefix: "auth-wbi-cached", codecs: primaryOrder,
                tryLook: primaryTryLook)
        } catch { lastError = error }
        if let error = lastError, shouldRetryWBIAnonymously(after: error) {
            do {
                return try await runStage("startupWBIAnonymous", keys: keys, cookie: anonCookie,
                    modePrefix: "anon-wbi-cached", codecs: primaryOrder, tryLook: anonymousTryLook)
            } catch { lastError = error }
        }
        guard let error = lastError, shouldRefreshWBIKeys(after: error) else {
            throw lastError ?? BiliAPIError.emptyPlayURL
        }
        let refreshedKeys = try await refreshPlaybackSigningKeys()
        do {
            return try await runStage("startupWBIRefreshed", keys: refreshedKeys, cookie: authCookie,
                modePrefix: "auth-wbi-refreshed", codecs: primaryOrder, tryLook: primaryTryLook)
        } catch { lastError = error }
        if let error = lastError, shouldRetryWBIAnonymously(after: error) || Self.isRiskControlSigningError(error) {
            do {
                return try await runStage("startupWBIRefreshedAnonymous", keys: refreshedKeys, cookie: anonCookie,
                    modePrefix: "anon-wbi-refreshed", codecs: primaryOrder, tryLook: anonymousTryLook)
            } catch { lastError = error }
        }
        if let error = lastError, shouldTryExtendedPlayURLCodecFallback(after: error) {
            let usesAnonymous = !anonCookie.isEmpty
            return try await runStage("startupWBIExtended", keys: refreshedKeys,
                cookie: usesAnonymous ? anonCookie : authCookie,
                modePrefix: usesAnonymous ? "anon-wbi-extended" : "auth-wbi-extended",
                codecs: PlayURLCodecPreference.extendedPlaybackOrder(requestedQuality: requestedQuality),
                tryLook: usesAnonymous ? anonymousTryLook : primaryTryLook)
        }
        throw lastError ?? BiliAPIError.emptyPlayURL
    }
    func startupWBISuppressionStatus() async -> StartupWBISuppressionStatus? {
        await state.startupWBISuppressionStatus()
    }
    nonisolated static func startupWBIRouteHintKey(bvid: String, cid: Int, requestedQuality: Int, accountMID: Int?,
        credentialVersion: Int) -> StartupWBIRouteHintKey {
        StartupWBIRouteHintKey(bvid: bvid, cid: cid, requestedQuality: requestedQuality, accountMID: accountMID,
            credentialVersion: credentialVersion)
    }
    func fetchRacedStartupPlayURL(bvid: String, cid: Int, page: Int?, requestedQuality: Int,
        requestLease: StartupPlayURLRequestLease?, requestSource: StartupPlayURLRequestSource
    ) async throws -> StartupPlayURLRaceResult? {
        try Task.checkCancellation()
        let raceStart = CACurrentMediaTime()
        let suppressionStatus = await startupWBISuppressionStatus()
        let piliPlusStyleEnabled = PiliPlusStylePlayURLSelectionExperiment.stored()
        let routeHint: StartupWBIRouteHint?
        if piliPlusStyleEnabled {
            let context = await playbackAPIRequestContext()
            routeHint = await state.startupWBIRouteHint(
                for: Self.startupWBIRouteHintKey(
                    bvid: bvid, cid: cid, requestedQuality: requestedQuality, accountMID: context.currentUserMID,
                    credentialVersion: context.playbackCredentialVersion))
        } else { routeHint = nil }
        let shouldRaceWBI = suppressionStatus == nil && routeHint != .webpageOnly
        let playbackEnvironment = PlaybackEnvironment.current
        let startupGrace = playbackEnvironment.preferredPlayURLStartupGrace
        let schedulingDecision = await StartupPlayURLRoutePerformanceStore.shared.decision(
            networkClass: playbackEnvironment.networkClass, wbiAvailable: shouldRaceWBI
        ).preferringWBIForPiliPlus(piliPlusStyleEnabled: piliPlusStyleEnabled, wbiAvailable: shouldRaceWBI)
        let routingPlan = StartupPlayURLRoutingPlan(schedulingDecision: schedulingDecision,
            shouldRaceWBI: shouldRaceWBI, piliPlusStyleEnabled: piliPlusStyleEnabled)
        let schedulerBaseMessage = shouldRaceWBI
            ? schedulingDecision.diagnosticMessage(piliPlusStyleEnabled: piliPlusStyleEnabled)
            : startupWBISuppressionMessage(mode: "adaptive", suppressionStatus: suppressionStatus, routeHint: routeHint)
        let schedulerMessage = piliPlusStyleEnabled
            ? "\(schedulerBaseMessage) strategy=\(PiliPlusStylePlayURLSelectionExperiment.currentStrategyKey) routeHint=\(routeHint?.rawValue ?? "none")"
            : schedulerBaseMessage
        let recordsFeedback =
            requestSource.recordsSchedulerFeedback && StartupPlayURLFeedbackEligibility.allows(requestLease)
        if recordsFeedback { await recordStartupSchedulerMessage(schedulerMessage, bvid: bvid) }
        var selection = StartupPlayURLFallbackSelection(requestedQuality: requestedQuality)
        var lastError: Error?
        let fallbackTracker = routingPlan.usesStaggeredFallback ? StartupPlayURLFallbackTracker(
                initialStatus: routingPlan.defersWebpageFallbackUntilWBIFailure ? .deferred : .waiting) : nil
        try Task.checkCancellation()
        let webpageHedge = routingPlan.startsWebpageHedge ? makePiliPlusWebpageHedge(bvid: bvid, page: page,
                delayNanoseconds: PiliPlusStylePlayURLSelectionExperiment.webpageHedgeDelayNanoseconds) : nil
        defer { webpageHedge?.task.cancel() }
        let result = await withTaskGroup(of: StartupPlayURLAttempt.self, returning: StartupPlayURLRaceResult?.self) { group in
            let parallelRoutes = routingPlan.parallelRoutes
            var remaining = parallelRoutes.count
            if routingPlan.usesStaggeredFallback, let primaryRoute = schedulingDecision.primaryRoute,
                let fallbackRoute = schedulingDecision.fallbackRoute {
                group.addTask(priority: .userInitiated) {
                    await self.startupPlayURLAttempt(
                        route: primaryRoute, bvid: bvid, cid: cid, page: page, requestedQuality: requestedQuality)
                }
                if !routingPlan.defersWebpageFallbackUntilWBIFailure {
                    group.addTask(priority: .utility) {
                        do {
                            try await Task.sleep(
                                nanoseconds: PlaybackStartupRequestSchedulingPolicy.staggeredFallbackDelayNanoseconds)
                        } catch {
                            await fallbackTracker?.markCancelledBeforeStart()
                            return StartupPlayURLAttempt(stage: "startupFallbackCancelled", route: nil,
                                elapsedMilliseconds: nil, data: nil, error: nil, isAuthoritativePlayURLSource: false)
                        }
                        guard !Task.isCancelled else {
                            await fallbackTracker?.markCancelledBeforeStart()
                            return StartupPlayURLAttempt(stage: "startupFallbackCancelled", route: nil,
                                elapsedMilliseconds: nil, data: nil, error: nil, isAuthoritativePlayURLSource: false)
                        }
                        await fallbackTracker?.markStarted()
                        return await self.startupPlayURLAttempt(
                            route: fallbackRoute, bvid: bvid, cid: cid, page: page, requestedQuality: requestedQuality)
                    }
                }
            } else {
                if startupGrace > 0 {
                    group.addTask(priority: .userInitiated) {
                        try? await Task.sleep(nanoseconds: startupGrace)
                        return StartupPlayURLAttempt(stage: "startupRaceTimeout", route: nil, elapsedMilliseconds: nil,
                            data: nil, error: nil, isAuthoritativePlayURLSource: false)
                    }
                }
                for route in parallelRoutes {
                    group.addTask(priority: .userInitiated) {
                        await self.startupPlayURLAttempt(
                            route: route, bvid: bvid, cid: cid, page: page, requestedQuality: requestedQuality)
                    }
                }
            }
            while let attempt = await group.next() {
                guard !Task.isCancelled else {
                    group.cancelAll()
                    return nil
                }
                if attempt.stage == "startupRaceTimeout" {
                    logPlayURLStage("startupRaceGraceExpired", bvid: bvid, cid: cid, start: raceStart)
                    continue
                }
                if attempt.stage == "startupFallbackCancelled" { continue }
                var shouldStartDeferredWebpageFallback = false
                if let data = attempt.data {
                    let result = StartupPlayURLRaceResult(
                        data: data,
                        isVerifiedUnavailablePreferredFallback: Self.canUseUnavailablePreferredStartupFallback(
                            data, requestedQuality: requestedQuality,
                            isAuthoritativeSource: attempt.isAuthoritativePlayURLSource))
                    let hasRequestedMedia = data.hasPlayableMediaQuality(requestedQuality)
                    let acceptsRequestedQuality = hasRequestedMedia || result.isVerifiedUnavailablePreferredFallback
                    if recordsFeedback {
                        await recordStartupRouteAttempt(attempt, accepted: acceptsRequestedQuality,
                            networkClass: playbackEnvironment.networkClass, requestLease: requestLease)
                        if attempt.route == .wbi { await recordStartupWBISuccess(bvid: bvid) }
                    }
                    if acceptsRequestedQuality {
                        if routingPlan.defersWebpageFallbackUntilWBIFailure, attempt.route == .wbi {
                            await fallbackTracker?.markNotNeeded()
                            webpageHedge?.task.cancel()
                        }
                        group.cancelAll()
                        await group.waitForAll()
                        if recordsFeedback {
                            let fallbackStatus = await startupFallbackStatus(
                                tracker: fallbackTracker, route: schedulingDecision.fallbackRoute)
                            await recordStartupSchedulerResult(
                                attempt, result: hasRequestedMedia ? "winner" : "unavailablePreferred",
                                requestedQuality: requestedQuality, bvid: bvid, fallbackStatus: fallbackStatus)
                        } else if requestSource.recordsSchedulerFeedback {
                            await recordStartupSchedulerResult(
                                attempt, result: "ignoredLate", requestedQuality: requestedQuality, bvid: bvid)
                        }
                        let stagePrefix =
                            hasRequestedMedia ? "startupRaceWinner" : "startupRaceUnavailablePreferredFallback"
                        logPlayURLStage(
                            "\(stagePrefix).\(attempt.stage)", bvid: bvid, cid: cid, start: raceStart, data: data)
                        return result
                    }
                    selection.observe(result, route: attempt.route)
                    if let stamped = selection.crossVerifiedFallback {
                        group.cancelAll()
                        await group.waitForAll()
                        logPlayURLStage(
                            "startupRaceCrossVerifiedFallback.\(attempt.stage)",
                            bvid: bvid, cid: cid, start: raceStart, data: stamped.data)
                        return stamped
                    }
                    logPreferredQualityMiss(
                        stage: attempt.stage, bvid: bvid, cid: cid, requestedQuality: requestedQuality, data: data)
                    shouldStartDeferredWebpageFallback = attempt.route == .wbi
                }
                if let error = attempt.error {
                    if recordsFeedback {
                        let fallbackStatus = await startupFallbackStatus(
                            tracker: fallbackTracker, route: schedulingDecision.fallbackRoute)
                        await recordStartupSchedulerResult(attempt, result: "failed",
                            requestedQuality: requestedQuality, bvid: bvid, fallbackStatus: fallbackStatus)
                        if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                            await recordStartupRouteAttempt(attempt, accepted: false,
                                networkClass: playbackEnvironment.networkClass, requestLease: requestLease)
                        }
                        if attempt.stage == "startupWBI" { await recordStartupWBIFailureIfNeeded(error, bvid: bvid) }
                    } else if requestSource.recordsSchedulerFeedback {
                        await recordStartupSchedulerResult(
                            attempt, result: "ignoredLate", requestedQuality: requestedQuality, bvid: bvid)
                    }
                    lastError = error
                    logPlayURLStage("\(attempt.stage)Fallback", bvid: bvid, cid: cid, start: raceStart, error: error)
                    shouldStartDeferredWebpageFallback = attempt.route == .wbi
                }
                // A diagnostic timer must not delay fallback once all real routes have completed.
                if remaining > 0 {
                    remaining -= 1
                    if remaining == 0 {
                        group.cancelAll()
                        break
                    }
                }
                guard !Task.isCancelled else { return nil }
                if shouldStartDeferredWebpageFallback,
                    let fallbackRoute = routingPlan.deferredFallbackRoute(forUnacceptableResultFrom: attempt.route) {
                    await fallbackTracker?.markStartedAfterWBIFailure()
                    group.addTask(priority: .userInitiated) {
                        await self.startupPlayURLAttempt(route: fallbackRoute, bvid: bvid, cid: cid, page: page,
                            requestedQuality: requestedQuality, webpageHedge: webpageHedge)
                    }
                }
            }
            guard !Task.isCancelled else { return nil }
            if let bestStartupResult = selection.best {
                logPlayURLStage(
                    "startupRaceBestFallback", bvid: bvid, cid: cid, start: raceStart, data: bestStartupResult.data)
                return bestStartupResult
            } else if let lastError {
                logPlayURLStage("startupRaceFailed", bvid: bvid, cid: cid, start: raceStart, error: lastError)
            }
            if let rescueResult = await appEndpointPlayURLRescue(
                bvid: bvid, cid: cid, requestedQuality: requestedQuality, raceStart: raceStart, lastError: lastError) {
                logPlayURLStage("startupAppEndpointRescueAccepted", bvid: bvid, cid: cid, start: raceStart,
                    data: rescueResult.data)
                return rescueResult
            }
            return nil
        }
        try Task.checkCancellation()
        return result
    }
    private func startupPlayURLAttempt(route: StartupPlayURLRoute, bvid: String, cid: Int, page: Int?,
        requestedQuality: Int, webpageHedge: PiliPlusWebpageHedge? = nil) async -> StartupPlayURLAttempt {
        let start = CACurrentMediaTime()
        let stage = route == .wbi ? "startupWBI" : "startupWebpage"
        do {
            let data: PlayURLData
            switch route {
            case .webpage:
                data = PiliPlusStylePlayURLSelectionExperiment.stored()
                    ? try await fetchPiliPlusStyleStartupFallbackPlayURL(
                        bvid: bvid, cid: cid, page: page, requestedQuality: requestedQuality, webpageHedge: webpageHedge
                    ) : try await fetchWebPagePlayURL(
                        bvid: bvid, cid: cid, page: page, preferredQuality: requestedQuality)
            case .wbi:
                if PiliPlusStylePlayURLSelectionExperiment.stored() {
                    data = try await fetchPiliPlusStyleStartupPlayURL(
                        bvid: bvid, cid: cid, requestedQuality: requestedQuality)
                } else {
                    let keys = try await fetchWBIKeys(priority: URLSessionTask.highPriority)
                    data = try await fetchWBIStartupPlayURL(
                        bvid: bvid, cid: cid, keys: keys, preferredQuality: requestedQuality)
                }
            }
            return StartupPlayURLAttempt(stage: stage, route: route,
                elapsedMilliseconds: max(Int(PlayerMetricsLog.elapsedMilliseconds(since: start).rounded()), 1),
                data: data, error: nil, isAuthoritativePlayURLSource: true)
        } catch {
            if let unavailable = error as? TargetQualityUnavailableError,
                let fallbackData = unavailable.fallbackData,
                fallbackData.hasPlayableStreamPayload
            {
                return StartupPlayURLAttempt(stage: stage, route: route,
                    elapsedMilliseconds: max(Int(PlayerMetricsLog.elapsedMilliseconds(since: start).rounded()), 1),
                    data: fallbackData, error: nil, isAuthoritativePlayURLSource: true)
            }
            return StartupPlayURLAttempt(stage: stage, route: route,
                elapsedMilliseconds: max(Int(PlayerMetricsLog.elapsedMilliseconds(since: start).rounded()), 1),
                data: nil, error: error, isAuthoritativePlayURLSource: true)
        }
    }
    private func recordStartupRouteAttempt(_ attempt: StartupPlayURLAttempt, accepted: Bool,
        networkClass: PlaybackEnvironment.NetworkClass, requestLease: StartupPlayURLRequestLease?) async {
        guard let route = attempt.route, let elapsedMilliseconds = attempt.elapsedMilliseconds else { return }
        _ = await StartupPlayURLRoutePerformanceStore.shared.record(
            route: route, networkClass: networkClass, elapsedMilliseconds: elapsedMilliseconds, accepted: accepted,
            requestLease: requestLease)
    }
    private nonisolated func startupWBISuppressionMessage(
        mode: String, suppressionStatus: StartupWBISuppressionStatus?, routeHint: StartupWBIRouteHint? = nil
    ) -> String {
        if routeHint == .webpageOnly {
            return
                "startupScheduler=\(mode) mode=webpageOnly wbi=suppressed source=routeHint reason=emptyPlayURL remaining=short"
        }
        guard let suppressionStatus else {
            return
                "startupScheduler=\(mode) mode=webpageOnly wbi=suppressed source=foreground reason=unknown remaining=-"
        }
        return
            "startupScheduler=\(mode) mode=webpageOnly wbi=suppressed source=foreground reason=\(suppressionStatus.reason) remaining=\(suppressionStatus.remainingMilliseconds)ms"
    }
    private func recordStartupWBISuccess(bvid: String) async {
        guard await state.recordStartupWBISuccess() else { return }
        await recordStartupSchedulerMessage(
            "startupWBIHealth source=foreground result=success action=reset", bvid: bvid)
    }
    private func recordStartupWBIFailureIfNeeded(_ error: Error, bvid: String) async {
        guard let reason = Self.startupWBIHealthFailureReason(for: error) else { return }
        let threshold = PlaybackStartupRequestSchedulingPolicy.wbiFailureThreshold
        switch await state.recordStartupWBIFailure(reason: reason) {
        case .observed(let consecutiveFailures):
            await recordStartupSchedulerMessage(
                "startupWBIHealth source=foreground result=failure reason=\(reason) failures=\(consecutiveFailures)/\(threshold) action=observe",
                bvid: bvid)
        case .suppressed(let status):
            await recordStartupSchedulerMessage(
                "startupWBIHealth source=foreground result=failure reason=\(status.reason) failures=\(threshold)/\(threshold) action=suppress remaining=\(status.remainingMilliseconds)ms",
                bvid: bvid)
        }
    }
    func recordStartupSchedulerMessage(_ message: String, bvid: String) async {
        await MainActor.run { PlayerMetricsLog.record(.startupScheduler, metricsID: bvid, message: message) }
    }
    private func recordStartupSchedulerResult(_ attempt: StartupPlayURLAttempt, result: String, requestedQuality: Int,
        bvid: String, fallbackStatus: String? = nil) async {
        guard let route = attempt.route else { return }
        let elapsed = attempt.elapsedMilliseconds.map { "\($0)ms" } ?? "-"
        let fallback = fallbackStatus.map { " fallback=\($0)" } ?? ""
        await recordStartupSchedulerMessage(
            "startupSchedulerResult result=\(result) route=\(route.rawValue) elapsed=\(elapsed) requestedQ=\(requestedQuality)\(fallback)",
            bvid: bvid)
    }
    private func startupFallbackStatus(tracker: StartupPlayURLFallbackTracker?, route: StartupPlayURLRoute?) async
        -> String {
        guard let route else { return "notScheduled" }
        guard let tracker else { return "\(route.rawValue):unknown" }
        return "\(route.rawValue):\(await tracker.currentStatus().rawValue)"
    }
    // MARK: - PiliPlus Selection
    func fetchPiliPlusStyleStartupPlayURL(bvid: String, cid: Int, requestedQuality: Int) async throws -> PlayURLData {
        let context = await playbackAPIRequestContext()
        let routeHintKey = Self.startupWBIRouteHintKey(bvid: bvid, cid: cid, requestedQuality: requestedQuality,
            accountMID: context.currentUserMID, credentialVersion: context.playbackCredentialVersion)
        let routeHint = await state.startupWBIRouteHint(for: routeHintKey)
        let queryQuality = Self.piliPlusPrimaryProbeQuality(requestedQuality: requestedQuality)
        let stageStart = CACurrentMediaTime()
        var keysElapsed: Double?
        var baseAttempt, rescueAttempt: PiliPlusWBIQualityAttempt?
        var requestCount = 0
        func recordDiagnostic(result: String, selectedQuality: Int?, availabilityData: PlayURLData?,
            error: Error? = nil)
        {
            let message = Self.piliPlusStylePlayURLDiagnosticMessage(
                result: result, requestedQuality: requestedQuality, queryQuality: queryQuality,
                selectedQuality: selectedQuality, requests: max(requestCount, 1),
                keysElapsedMilliseconds: keysElapsed, requestElapsedMilliseconds: baseAttempt?.elapsedMilliseconds,
                selectionElapsedMilliseconds: (rescueAttempt ?? baseAttempt)?.selectionElapsedMilliseconds,
                totalElapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: stageStart), routeHint: routeHint,
                availabilityData: availabilityData, targetResponseDiagnostic: baseAttempt?.responseDiagnostic,
                rescueQueryQuality: rescueAttempt?.queryQuality,
                rescueRequestElapsedMilliseconds: rescueAttempt?.elapsedMilliseconds,
                rescueResponseDiagnostic: rescueAttempt?.responseDiagnostic, error: error)
            Task { @MainActor in PlayerMetricsLog.record(.startupScheduler, metricsID: bvid, message: message) }
        }
        do {
            let keysStart = CACurrentMediaTime()
            var activeKeys = try await fetchWBIKeys(priority: URLSessionTask.highPriority)
            keysElapsed = PlayerMetricsLog.elapsedMilliseconds(since: keysStart)
            let initialAttempt = await fetchPiliPlusWBIQualityAttempt(
                bvid: bvid, cid: cid, queryQuality: queryQuality, requestedQuality: requestedQuality, keys: activeKeys,
                context: context)
            requestCount += 1
            baseAttempt = initialAttempt
            var selectedAttempt = initialAttempt
            if !selectedAttempt.isSuccessful, let error = selectedAttempt.error, Self.isRiskControlSigningError(error),
                let refreshedKeys = try? await refreshPlaybackSigningKeys()
            {
                activeKeys = refreshedKeys
                let refreshedAttempt = await fetchPiliPlusWBIQualityAttempt(
                    bvid: bvid, cid: cid, queryQuality: queryQuality, requestedQuality: requestedQuality,
                    keys: activeKeys, context: context)
                requestCount += 1
                baseAttempt = refreshedAttempt
                selectedAttempt = refreshedAttempt
            }
            if !selectedAttempt.isSuccessful, let error = selectedAttempt.error,
                let rescueQuality = Self.piliPlusCompatibilityRescueProbeQuality(
                    requestedQuality: requestedQuality, baseQuality: queryQuality),
                Self.shouldRunPiliPlusCompatibilityRescueQuery(after: error, rescueQuality: rescueQuality) {
                let attemptedRescue = await fetchPiliPlusWBIQualityAttempt(
                    bvid: bvid, cid: cid, queryQuality: rescueQuality, requestedQuality: requestedQuality,
                    keys: activeKeys, context: context)
                requestCount += 1
                rescueAttempt = attemptedRescue
                if attemptedRescue.isSuccessful { selectedAttempt = attemptedRescue }
            }
            guard selectedAttempt.isSuccessful, let data = selectedAttempt.data,
                let selectedQuality = selectedAttempt.selectedQuality
            else {
                let finalError = rescueAttempt?.error ?? selectedAttempt.error ?? BiliAPIError.emptyPlayURL
                let hasPlayableFallbackPayload = (rescueAttempt?.data ?? selectedAttempt.data)?
                    .hasPlayableStreamPayload == true
                if Self.shouldRescuePiliPlusWBI(after: finalError), !hasPlayableFallbackPayload {
                    await state.storeStartupWBIRouteHint(.webpageOnly, for: routeHintKey)
                }
                throw finalError
            }
            try Task.checkCancellation()
            recordDiagnostic(result: "success", selectedQuality: selectedQuality, availabilityData: data)
            PlayerMetricsLog.logger.info(
                "piliPlusStyleStartupSelection bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) requested=\(requestedQuality, privacy: .public) query=\(queryQuality, privacy: .public) selected=\(selectedQuality, privacy: .public) requests=\(requestCount, privacy: .public) codec=automatic"
            )
            return data
        } catch {
            guard !Task.isCancelled else { throw error }
            recordDiagnostic(
                result: "failure",
                selectedQuality: (rescueAttempt ?? baseAttempt)?.data.flatMap {
                    Self.startupCandidateQuality(in: $0, requestedQuality: requestedQuality)
                }, availabilityData: (rescueAttempt ?? baseAttempt)?.data, error: error)
            throw error
        }
    }
    private func fetchPiliPlusWBIQualityAttempt(bvid: String, cid: Int, queryQuality: Int, requestedQuality: Int,
        keys: WBIKeys, context: PlaybackAPIRequestContext) async -> PiliPlusWBIQualityAttempt {
        let requestStart = CACurrentMediaTime()
        var diagnosticData: PlayURLData?
        var selectionElapsed: Double?
        var responseDiagnostic: String?
        do {
            let requestTask = Task<BiliResponse<PlayURLData>, Error>(priority: .userInitiated) { [self] in
                let query = Self.piliPlusStylePlayURLQuery(
                    bvid: bvid, cid: cid, qn: queryQuality,
                    tryLook: Self.shouldUseTryLook(
                        isLoggedIn: context.isLoggedIn, anonymous1080PEnabled: context.anonymous1080PEnabled))
                return try await get(
                    base: baseURL, path: "/x/player/wbi/playurl", query: WBISigner.sign(query, keys: keys),
                    referer: "https://www.bilibili.com/video/\(BiliVideoID.canonicalPlayableID(bvid))",
                    userAgent: userAgent(for: .web), cookieHeader: context.cookieHeader,
                    cachePolicy: .reloadIgnoringLocalCacheData, priority: URLSessionTask.highPriority)
            }
            defer { requestTask.cancel() }
            let response = try await Self.awaitSharedTask(requestTask)
            responseDiagnostic = Self.piliPlusWBIResponseDiagnosticMessage(
                queryQuality: queryQuality, response: response, isLoggedIn: context.isLoggedIn,
                hasSESSDATA: Self.cookieValue(named: "SESSDATA", in: context.cookieHeader) != nil,
                hasDedeUserID: Self.cookieValue(named: "DedeUserID", in: context.cookieHeader) != nil,
                hasAccessKey: context.appAccessKey?.isEmpty == false,
                accountPurposeEnabled: context.isAccountPurposeEnabled)
            diagnosticData = response.payload
            let data = try requirePlayURLData(response, requirePlayablePayload: true)
            diagnosticData = data
            let selectionStart = CACurrentMediaTime()
            let selectedQuality = Self.startupCandidateQuality(in: data, requestedQuality: requestedQuality)
            selectionElapsed = PlayerMetricsLog.elapsedMilliseconds(since: selectionStart)
            guard let selectedQuality else {
                throw TargetQualityUnavailableError(
                    requestedQuality: requestedQuality, fallbackQuality: nil, fallbackData: data)
            }
            guard Self.canUsePiliPlusCompatibilityResponse(data, requestedQuality: requestedQuality) else {
                throw TargetQualityUnavailableError(
                    requestedQuality: requestedQuality, fallbackQuality: selectedQuality, fallbackData: data)
            }
            return PiliPlusWBIQualityAttempt(queryQuality: queryQuality, selectedQuality: selectedQuality, data: data,
                elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: requestStart),
                selectionElapsedMilliseconds: selectionElapsed, responseDiagnostic: responseDiagnostic, error: nil)
        } catch {
            return PiliPlusWBIQualityAttempt(queryQuality: queryQuality, selectedQuality: nil, data: diagnosticData,
                elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: requestStart),
                selectionElapsedMilliseconds: selectionElapsed, responseDiagnostic: responseDiagnostic, error: error)
        }
    }
    nonisolated static func piliPlusWBIResponseDiagnosticMessage(
        queryQuality: Int, response: BiliResponse<PlayURLData>, isLoggedIn: Bool, hasSESSDATA: Bool,
        hasDedeUserID: Bool, hasAccessKey: Bool, accountPurposeEnabled: Bool) -> String {
        func bit(_ value: Bool) -> Int { value ? 1 : 0 }
        let payload = response.payload
        return ["q\(queryQuality)", "outer\(response.code)", "inner\(payload?.code.map(String.init) ?? "-")",
            "payload\(bit(payload != nil))", "dashV\(payload?.dash?.video?.count ?? 0)",
            "dashA\(payload?.dash?.audio?.count ?? 0)", "durl\(payload?.durl?.count ?? 0)",
            "accept\(payload?.acceptQuality?.count ?? 0)", "support\(payload?.supportFormats?.count ?? 0)",
            "loggedIn\(bit(isLoggedIn))", "sess\(bit(hasSESSDATA))", "dede\(bit(hasDedeUserID))",
            "access\(bit(hasAccessKey))", "purpose\(bit(accountPurposeEnabled))"].joined(separator: ":")
    }
    nonisolated static func piliPlusStylePlayURLDiagnosticMessage(
        result: String, requestedQuality: Int, queryQuality: Int? = nil, selectedQuality: Int?, requests: Int,
        keysElapsedMilliseconds: Double?, requestElapsedMilliseconds: Double?, selectionElapsedMilliseconds: Double?,
        totalElapsedMilliseconds: Double, routeHint: StartupWBIRouteHint? = nil, availabilityData: PlayURLData? = nil,
        targetResponseDiagnostic: String? = nil, rescueQueryQuality: Int? = nil,
        rescueRequestElapsedMilliseconds: Double? = nil, rescueResponseDiagnostic: String? = nil, error: Error? = nil
    ) -> String {
        let duration = { (ms: Double?) in ms.map { "\(Int($0.rounded()))ms" } ?? "-" }
        var parts = ["piliPlusStylePlayURL", "result=\(result)",
            "route=\(rescueQueryQuality == nil ? "baseQualityWBI" : "baseThenRescueWBI")",
            "strategy=\(PiliPlusStylePlayURLSelectionExperiment.currentStrategyKey)", "target=\(requestedQuality)",
            "queryQ=\(queryQuality ?? requestedQuality)", "routeHint=\(routeHint?.rawValue ?? "none")",
            "selected=\(selectedQuality.map(String.init) ?? "-")", "requests=\(requests)",
            "keys=\(duration(keysElapsedMilliseconds))", "request=\(duration(requestElapsedMilliseconds))",
            "selection=\(duration(selectionElapsedMilliseconds))", "total=\(duration(totalElapsedMilliseconds))"]
        if let availabilityData { parts.append(availabilityData.targetQualityAvailabilitySummary(requestedQuality)) }
        if let targetResponseDiagnostic { parts.append("baseResponse=\(targetResponseDiagnostic)") }
        if let rescueQueryQuality {
            parts.append("rescueQ=\(rescueQueryQuality)")
            parts.append("rescue=\(duration(rescueRequestElapsedMilliseconds))")
        }
        if let rescueResponseDiagnostic { parts.append("rescueResponse=\(rescueResponseDiagnostic)") }
        if let error { parts.append("reason=\(sanitizedPiliPlusStylePlayURLError(error))") }
        return parts.joined(separator: " ")
    }
    nonisolated static func piliPlusStartupFallbackDiagnosticMessage(
        result: String, route: String, requestedQuality: Int, selectedQuality: Int?, legacyResult: String,
        legacyElapsedMilliseconds: Double?, standardWBIResult: String = "notStarted", standardWBIQuality: Int? = nil,
        standardWBIElapsedMilliseconds: Double? = nil, webpageElapsedMilliseconds: Double?,
        totalElapsedMilliseconds: Double, legacyError: Error? = nil, standardWBIError: Error? = nil,
        webpageError: Error? = nil) -> String {
        let duration = { (ms: Double?) in ms.map { "\(Int($0.rounded()))ms" } ?? "-" }
        var parts = ["piliPlusFallback", "result=\(result)", "route=\(route)",
            "strategy=\(PiliPlusStylePlayURLSelectionExperiment.currentStrategyKey)", "target=\(requestedQuality)",
            "selected=\(selectedQuality.map(String.init) ?? "-")", "legacyResult=\(legacyResult)",
            "legacy=\(duration(legacyElapsedMilliseconds))", "wbiResult=\(standardWBIResult)",
            "wbiQ=\(standardWBIQuality.map(String.init) ?? "-")", "wbi=\(duration(standardWBIElapsedMilliseconds))",
            "webpage=\(duration(webpageElapsedMilliseconds))", "total=\(duration(totalElapsedMilliseconds))"]
        if let legacyError { parts.append("legacyReason=\(sanitizedPiliPlusStylePlayURLError(legacyError))") }
        if let standardWBIError { parts.append("wbiReason=\(sanitizedPiliPlusStylePlayURLError(standardWBIError))") }
        if let webpageError { parts.append("webpageReason=\(sanitizedPiliPlusStylePlayURLError(webpageError))") }
        return parts.joined(separator: " ")
    }
    nonisolated static func piliPlusPrimaryProbeQuality(requestedQuality: Int) -> Int {
        requestedQuality == 116 ? 112 : requestedQuality
    }
    nonisolated static func piliPlusCompatibilityRescueProbeQuality(requestedQuality: Int, baseQuality: Int) -> Int? {
        (requestedQuality > 80 && baseQuality > 80) ? 80 : nil
    }
    nonisolated static func shouldRescuePiliPlusWBI(after error: Error) -> Bool {
        if error is TargetQualityUnavailableError { return true }
        if case .emptyPlayURL = error as? BiliAPIError { return true }
        return false
    }
    nonisolated static func shouldRunPiliPlusCompatibilityRescueQuery(
        after error: Error, rescueQuality: Int
    ) -> Bool {
        guard shouldRescuePiliPlusWBI(after: error) else { return false }
        if let unavailable = error as? TargetQualityUnavailableError,
            let fallbackQuality = unavailable.fallbackQuality,
            unavailable.fallbackData?.hasPlayableStreamPayload == true,
            fallbackQuality >= rescueQuality
        {
            return false
        }
        return true
    }
    private nonisolated static func sanitizedPiliPlusStylePlayURLError(_ error: Error) -> String {
        if error is TargetQualityUnavailableError { return "targetQualityUnavailable" }
        if let error = error as? BiliAPIError {
            switch error {
            case .invalidURL: return "invalidURL"
            case .emptyData: return "emptyData"
            case .api(let code, _): return "api\(code)"
            case .missingPayload: return "missingPayload"
            case .missingSESSDATA: return "missingSESSDATA"
            case .missingCSRF: return "missingCSRF"
            case .emptyPlayURL: return "emptyPlayURL"
            case .unsupportedHardwarePlayback: return "unsupportedHardwarePlayback"
            }
        }
        if let error = error as? URLError { return "url\(error.errorCode)" }
        return String(describing: type(of: error)).replacingOccurrences(of: " ", with: "_")
    }
}
