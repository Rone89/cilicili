import Foundation
import Network
import QuartzCore
import os

enum HLSRemoteRangeStreamer {
    nonisolated struct StreamResult: Sendable {
        let cachePayload: VideoRangeStreamCachePayload?
        let keptConnectionAlive: Bool
        let bytesReceived: Int
        let finalSourceURL: URL
        let resumedCount: Int
        let stalledURLs: [URL]
        let finalLegBytes: Int64
    }
    nonisolated struct HedgedStreamResult: Sendable {
        let sourceURL: URL
        let sourceIndex: Int
        let cachePayload: VideoRangeStreamCachePayload?
        let keptConnectionAlive: Bool
        let bytesReceived: Int
        let firstChunkElapsedMilliseconds: Double
        let resumedCount: Int
        let stalledURLs: [URL]
        let finalLegBytes: Int64
    }
    private enum WatchdogTrigger: Sendable {
        case stall(TimeInterval)
        case slowdown
    }
    nonisolated private final class LegWatchdogState: Sendable {
        struct Snapshot: Sendable {
            var lastActivityAt: CFTimeInterval
            var legBytesReceived: Int64 = 0
            var trigger: WatchdogTrigger?
        }
        private let lock: OSAllocatedUnfairLock<Snapshot>
        init(startedAt: CFTimeInterval) {
            self.lock = OSAllocatedUnfairLock(initialState: Snapshot(lastActivityAt: startedAt))
        }
        func recordBytes(_ count: Int, at now: CFTimeInterval) {
            lock.withLock {
                $0.lastActivityAt = now
                $0.legBytesReceived += Int64(count)
            }
        }
        func snapshot() -> Snapshot { lock.withLock { $0 } }
        func triggerIfUnset(_ reason: WatchdogTrigger) -> Bool {
            lock.withLock { state in
                guard state.trigger == nil else { return false }
                state.trigger = reason
                return true
            }
        }
        func currentTrigger() -> WatchdogTrigger? { lock.withLock { $0.trigger } }
    }

    private struct StreamCacheAppendError: Error {
        let underlying: Error
    }

    private nonisolated static func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        if let remoteFailure = error as? HLSBridgeRemoteFailure, remoteFailure.category == .cancelled { return true }
        return false
    }

    private nonisolated static func writeToSink(_ data: Data, sink: any HLSRangeOutputSink) async throws {
        do {
            try await sink.write(data)
        } catch let localError as HLSRangeLocalConnectionError {
            throw localError
        } catch {
            throw HLSRangeLocalConnectionError(underlying: error)
        }
    }

    /// Delivers `outbound` to `sink`, updates `totalBodyBytesSent`, and clears `pendingChunk`
    /// before appending raw bytes to `cache`, so a cache write error never causes already
    /// delivered bytes to be sent a second time.
    private nonisolated static func flushPendingChunk(
        outbound: Data, pendingChunk: inout Data, sink: any HLSRangeOutputSink,
        cache: VideoRangeStreamCacheCollector?, totalBodyBytesSent: inout Int64
    ) async throws {
        try await writeToSink(outbound, sink: sink)
        totalBodyBytesSent += Int64(outbound.count)
        let raw = pendingChunk
        pendingChunk.removeAll(keepingCapacity: true)
        do {
            try cache?.append(raw)
        } catch {
            cache?.cancel()
            throw StreamCacheAppendError(underlying: error)
        }
    }

    /// One resumed range. Only bytes accepted by the sink contribute to the next Range offset.
    nonisolated struct ContinuationBuffer {
        private let length: Int64
        private let chunkSize: Int
        private var pending = Data()
        private(set) var sentBytes: Int64 = 0
        var receivedBytes: Int64 { sentBytes + Int64(pending.count) }

        init(length: Int64, chunkSize: Int) {
            self.length = length
            self.chunkSize = chunkSize
            pending.reserveCapacity(chunkSize)
        }

        mutating func consume(
            _ chunks: AsyncThrowingStream<Data, Error>, sink: any HLSRangeOutputSink,
            cache: VideoRangeStreamCacheCollector?, onBytes: (Int) -> Void
        ) async throws {
            for try await chunk in chunks {
                try Task.checkCancellation()
                guard !chunk.isEmpty else { continue }
                let remaining = length - receivedBytes
                guard remaining > 0 else { break }
                let count = min(chunk.count, Int(remaining))
                onBytes(count)
                pending.append(chunk.prefix(count))
                if pending.count >= chunkSize {
                    try await flush(to: sink, cache: cache)
                }
            }
            try Task.checkCancellation()
            try await flush(to: sink, cache: cache)
        }

        mutating func flush(to sink: any HLSRangeOutputSink, cache: VideoRangeStreamCacheCollector?) async throws {
            guard !pending.isEmpty else { return }
            try Task.checkCancellation()
            try await writeToSink(pending, sink: sink)
            sentBytes += Int64(pending.count)
            // A cache write failure must never cause already delivered bytes to be sent again.
            defer { pending.removeAll(keepingCapacity: true) }
            do {
                try cache?.append(pending)
            } catch {
                cache?.cancel()
                throw error
            }
        }
    }

    nonisolated static func makeRangeRequest(url: URL, range: HTTPByteRange, headers: [String: String]
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = range.length > 1_500_000 ? 6.0 : 4.0
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        request.setValue("bytes=\(range.start)-\(range.endInclusive)", forHTTPHeaderField: "Range")
        return request
    }
    nonisolated static func stream(
        range: HTTPByteRange, from url: URL, fallbackURLs: [URL] = [], headers: [String: String], responseHeader: Data,
        connection: NWConnection, cacheLimit: Int64, startupChunkSize: Int = 32 * 1024,
        transform: HLSMediaSegmentTransform? = nil, closesConnection: Bool = true,
        transferSnapshot: HLSPlaybackTransferSnapshot = .startupDefault,
        environment: PlaybackEnvironment = .current,
        paceMeter: HLSTransferPaceMeter = .shared,
        transport: any HLSRemoteRangeTransport = HLSRemoteRangeSystemTransport.shared,
        initialLegStartedAt: CFTimeInterval? = nil,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil,
        onFirstChunkSent: (@Sendable (Int) async -> Void)? = nil) async throws -> StreamResult {
        try await streamResilient(
            range: range, from: url, fallbackURLs: fallbackURLs, headers: headers, responseHeader: responseHeader,
            sink: NWConnectionRangeSink(connection: connection), cacheLimit: cacheLimit,
            startupChunkSize: startupChunkSize, transform: transform, closesConnection: closesConnection,
            transferSnapshot: transferSnapshot, environment: environment, paceMeter: paceMeter,
            transport: transport, initialLegStartedAt: initialLegStartedAt,
            onFirstByteReceived: onFirstByteReceived, onFirstChunkSent: onFirstChunkSent)
    }

    nonisolated static func streamResilient(
        range: HTTPByteRange, from url: URL, fallbackURLs: [URL] = [], headers: [String: String], responseHeader: Data,
        sink: any HLSRangeOutputSink, cacheLimit: Int64, startupChunkSize: Int = 32 * 1024,
        transform: HLSMediaSegmentTransform? = nil, closesConnection: Bool = true,
        transferSnapshot: HLSPlaybackTransferSnapshot = .startupDefault,
        environment: PlaybackEnvironment = .current,
        paceMeter: HLSTransferPaceMeter = .shared,
        transport: any HLSRemoteRangeTransport = HLSRemoteRangeSystemTransport.shared,
        stallCheckIntervalNanoseconds: UInt64 = 200_000_000,
        stallTimeoutOverrideSeconds: TimeInterval? = nil,
        initialLegStartedAt: CFTimeInterval? = nil,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil,
        onFirstChunkSent: (@Sendable (Int) async -> Void)? = nil) async throws -> StreamResult {
        let allURLs = ([url] + fallbackURLs).removingDuplicates()
        let cacheCollector = VideoRangeStreamCacheCollector(range: range, cacheLimit: cacheLimit)
        let chunkSize = min(max(startupChunkSize, 24 * 1024), 96 * 1024)
        let overallStart = CACurrentMediaTime()

        var didStartResponse = false
        var didNotifyFirstChunk = false
        var didApplyTransform = false
        var totalBodyBytesSent: Int64 = 0
        var activeURLIndex = 0
        var resumeCount = 0
        var stalledURLs: [URL] = []
        var lastLegBytes: Int64 = 0

        while true {
            try Task.checkCancellation()
            guard let legRange = totalBodyBytesSent == 0
                ? range
                : HLSMidStreamResumePolicy.remainingRange(originalRange: range, sentBytes: totalBodyBytesSent)
            else { break }

            let currentURL = allURLs[activeURLIndex]
            let hasAlternateSource = allURLs.count > 1
            let legStart = CACurrentMediaTime()
            let effectiveLegStart = (resumeCount == 0 && totalBodyBytesSent == 0)
                ? (initialLegStartedAt ?? legStart)
                : legStart
            let request = makeRangeRequest(url: currentURL, range: legRange, headers: headers)
            let legStream = transport.start(request: request)
            let watchdogState = LegWatchdogState(startedAt: effectiveLegStart)
            let stallTimeout = stallTimeoutOverrideSeconds
                ?? paceMeter.midStreamStallTimeoutSeconds(
                    rangeLength: legRange.length, hasAlternateSource: hasAlternateSource,
                    snapshot: transferSnapshot, environment: environment)

            let watchdogTask = Task(priority: .utility) {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: stallCheckIntervalNanoseconds)
                    if Task.isCancelled { return }
                    let now = CACurrentMediaTime()
                    let state = watchdogState.snapshot()
                    if now - state.lastActivityAt >= stallTimeout {
                        if watchdogState.triggerIfUnset(.stall(stallTimeout)) {
                            legStream.cancel()
                        }
                        return
                    }
                    if hasAlternateSource,
                        paceMeter.shouldSwitchForMidStreamSlowdown(
                            receivedBytes: state.legBytesReceived,
                            totalBytes: legRange.length,
                            elapsedSeconds: max(now - effectiveLegStart, 0.001),
                            snapshot: transferSnapshot,
                            hasAlternateSource: true,
                            environment: environment)
                    {
                        if watchdogState.triggerIfUnset(.slowdown) {
                            legStream.cancel()
                        }
                        return
                    }
                }
            }

            var pendingChunk = Data()
            pendingChunk.reserveCapacity(chunkSize)
            var didNotifyFirstByte = false
            var legBytesReceived: Int64 = 0

            let legError: Error? = await withTaskCancellationHandler {
                defer {
                    watchdogTask.cancel()
                    legStream.cancel()
                }
                do {
                    let response: URLResponse
                    do {
                        response = try await legStream.response()
                    } catch let error as URLError {
                        if let trigger = watchdogState.currentTrigger() {
                            throw watchdogFailure(trigger, url: currentURL, range: legRange)
                        }
                        throw HLSBridgeRemoteFailure.urlSession(error, url: currentURL, range: legRange)
                    } catch {
                        if let trigger = watchdogState.currentTrigger() {
                            throw watchdogFailure(trigger, url: currentURL, range: legRange)
                        }
                        throw error
                    }
                    try HLSRemoteRangeResponseValidator.validate(response, requestedRange: legRange, url: currentURL)
                    watchdogState.recordBytes(0, at: CACurrentMediaTime())

                    for try await rawData in legStream.chunks {
                        try Task.checkCancellation()
                        guard !rawData.isEmpty else { continue }
                        let remainingAllowed = range.length - totalBodyBytesSent - Int64(pendingChunk.count)
                        if remainingAllowed <= 0 { break }
                        let data: Data = rawData.count > Int(remainingAllowed)
                            ? Data(rawData.prefix(Int(remainingAllowed)))
                            : rawData
                        let now = CACurrentMediaTime()
                        legBytesReceived += Int64(data.count)
                        watchdogState.recordBytes(data.count, at: now)
                        if !didNotifyFirstByte, totalBodyBytesSent == 0 {
                            didNotifyFirstByte = true
                            onFirstByteReceived?(
                                currentURL, data.count, max((now - legStart) * 1_000, 0), now)
                        }
                        pendingChunk.append(data)
                        if pendingChunk.count >= chunkSize,
                            let outboundChunk = resolveOutboundChunk(
                                pendingChunk, transform: transform, didApplyTransform: &didApplyTransform,
                                allowIncomplete: false)
                        {
                            if !didStartResponse {
                                try await writeToSink(responseHeader, sink: sink)
                                didStartResponse = true
                            }
                            try await flushPendingChunk(
                                outbound: outboundChunk, pendingChunk: &pendingChunk, sink: sink,
                                cache: cacheCollector, totalBodyBytesSent: &totalBodyBytesSent)
                            if !didNotifyFirstChunk {
                                didNotifyFirstChunk = true
                                await onFirstChunkSent?(outboundChunk.count)
                            }
                        }
                    }

                    if !pendingChunk.isEmpty,
                        let outboundChunk = resolveOutboundChunk(
                            pendingChunk, transform: transform, didApplyTransform: &didApplyTransform,
                            allowIncomplete: true)
                    {
                        if !didStartResponse {
                            try await writeToSink(responseHeader, sink: sink)
                            didStartResponse = true
                        }
                        try await flushPendingChunk(
                            outbound: outboundChunk, pendingChunk: &pendingChunk, sink: sink,
                            cache: cacheCollector, totalBodyBytesSent: &totalBodyBytesSent)
                        if !didNotifyFirstChunk {
                            didNotifyFirstChunk = true
                            await onFirstChunkSent?(outboundChunk.count)
                        }
                    }

                    if let trigger = watchdogState.currentTrigger() {
                        throw watchdogFailure(trigger, url: currentURL, range: legRange)
                    }
                    if !didNotifyFirstChunk {
                        throw HLSBridgeRemoteFailure.emptyResponse(url: currentURL, range: legRange)
                    }
                    if totalBodyBytesSent < range.length {
                        throw HLSBridgeRemoteFailure.truncatedResponse(
                            url: currentURL, range: legRange, receivedBytes: legBytesReceived)
                    }
                    return nil
                } catch {
                    if let trigger = watchdogState.currentTrigger(),
                        !(error is HLSRangeLocalConnectionError), !(error is StreamCacheAppendError)
                    {
                        return watchdogFailure(trigger, url: currentURL, range: legRange)
                    }
                    return error
                }
            } onCancel: {
                legStream.cancel()
            }

            let legElapsedMs = max((CACurrentMediaTime() - effectiveLegStart) * 1_000, 0)
            lastLegBytes = legBytesReceived

            guard let legError else {
                // Leg finished the full advertised Content-Length cleanly!
                paceMeter.recordTransfer(bytes: legBytesReceived, elapsedMilliseconds: legElapsedMs)
                break
            }

            if let localError = legError as? HLSRangeLocalConnectionError {
                cacheCollector?.cancel()
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(localError.underlying)
            }
            if let cacheError = legError as? StreamCacheAppendError {
                cacheCollector?.cancel()
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(cacheError.underlying)
            }

            // Before interrupting, flush any valid contiguous buffered bytes already received
            // on an already-started stream so the continuation offset is 100% exact.
            if !Task.isCancelled && !isCancellationError(legError) && didStartResponse && !pendingChunk.isEmpty
                && (transform == nil || didApplyTransform)
            {
                do {
                    try await flushPendingChunk(
                        outbound: pendingChunk, pendingChunk: &pendingChunk, sink: sink, cache: cacheCollector,
                        totalBodyBytesSent: &totalBodyBytesSent)
                } catch let localError as HLSRangeLocalConnectionError {
                    cacheCollector?.cancel()
                    sink.close()
                    throw HLSRangeStreamError.responseAlreadyStarted(localError.underlying)
                } catch let cacheError as StreamCacheAppendError {
                    cacheCollector?.cancel()
                    sink.close()
                    throw HLSRangeStreamError.responseAlreadyStarted(cacheError.underlying)
                } catch {
                    cacheCollector?.cancel()
                    sink.close()
                    throw HLSRangeStreamError.responseAlreadyStarted(error)
                }
            }

            if !didStartResponse {
                cacheCollector?.cancel()
                throw legError
            }

            let canResume = HLSMidStreamResumePolicy.canResumeMidStream(
                didStartResponse: didStartResponse,
                totalBodyBytesSent: totalBodyBytesSent,
                expectedLength: range.length,
                transform: transform,
                didApplyTransform: didApplyTransform,
                resumeCount: resumeCount,
                elapsedSinceStart: CACurrentMediaTime() - overallStart,
                hasAlternateSource: hasAlternateSource,
                isLocalConnectionError: false,
                error: legError)

            guard canResume else {
                cacheCollector?.cancel()
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(legError)
            }

            stalledURLs.append(currentURL)
            resumeCount += 1
            let nextIndex = hasAlternateSource ? (activeURLIndex + 1) % allURLs.count : activeURLIndex
            let switchedSource = nextIndex != activeURLIndex
            activeURLIndex = nextIndex
            PlayerMetricsLog.logger.info(
                "hlsProxyMidStreamResume attempt=\(resumeCount, privacy: .public) switched=\(switchedSource, privacy: .public) sent=\(totalBodyBytesSent, privacy: .public)/\(range.length, privacy: .public) fromHost=\(currentURL.host ?? "-", privacy: .public) toHost=\(allURLs[activeURLIndex].host ?? "-", privacy: .public) reason=\(legError.localizedDescription, privacy: .public)"
            )
            let retryDelay = HLSMidStreamResumePolicy.retryDelayNanoseconds(
                resumeAttempt: resumeCount, switchedSource: switchedSource)
            if retryDelay > 0 {
                try await Task.sleep(nanoseconds: retryDelay)
            }
        }

        let keptConnectionAlive = !closesConnection && totalBodyBytesSent == range.length
        if !keptConnectionAlive { sink.close() }
        return StreamResult(
            cachePayload: try cacheCollector?.finish(),
            keptConnectionAlive: keptConnectionAlive,
            bytesReceived: Int(clamping: totalBodyBytesSent),
            finalSourceURL: allURLs[activeURLIndex],
            resumedCount: resumeCount,
            stalledURLs: stalledURLs,
            finalLegBytes: lastLegBytes)
    }

    private nonisolated static func watchdogFailure(
        _ trigger: WatchdogTrigger, url: URL?, range: HTTPByteRange
    ) -> HLSBridgeRemoteFailure {
        switch trigger {
        case .stall(let seconds):
            return HLSBridgeRemoteFailure.midStreamStall(url: url, range: range, stallSeconds: seconds)
        case .slowdown:
            return HLSBridgeRemoteFailure.midStreamSlowdown(url: url, range: range)
        }
    }

    nonisolated static func streamPrefetchedWithHedge(
        prefetchedStream: any HLSRemoteRangeTransportStream,
        prefetchedURL: URL,
        prefetchedStartedAt: CFTimeInterval,
        alternateURLs: [URL],
        range: HTTPByteRange,
        headers: [String: String],
        responseHeader: Data,
        connection: NWConnection,
        cacheLimit: Int64,
        startupChunkSize: Int = 32 * 1024,
        transform: HLSMediaSegmentTransform? = nil,
        closesConnection: Bool = true,
        hedgeDelayNanoseconds: UInt64,
        transferSnapshot: HLSPlaybackTransferSnapshot = .startupDefault,
        environment: PlaybackEnvironment = .current,
        paceMeter: HLSTransferPaceMeter = .shared,
        transport: any HLSRemoteRangeTransport = HLSRemoteRangeSystemTransport.shared,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil,
        onFirstChunkSent: (@Sendable (Int) async -> Void)? = nil
    ) async throws -> StreamResult {
        try await streamPrefetchedWithHedge(
            prefetchedStream: prefetchedStream, prefetchedURL: prefetchedURL,
            prefetchedStartedAt: prefetchedStartedAt, alternateURLs: alternateURLs, range: range, headers: headers,
            responseHeader: responseHeader, sink: NWConnectionRangeSink(connection: connection), cacheLimit: cacheLimit,
            startupChunkSize: startupChunkSize, transform: transform, closesConnection: closesConnection,
            hedgeDelayNanoseconds: hedgeDelayNanoseconds, transferSnapshot: transferSnapshot, environment: environment,
            paceMeter: paceMeter, transport: transport, onFirstByteReceived: onFirstByteReceived,
            onFirstChunkSent: onFirstChunkSent)
    }

    nonisolated static func streamPrefetchedWithHedge(
        prefetchedStream: any HLSRemoteRangeTransportStream,
        prefetchedURL: URL,
        prefetchedStartedAt: CFTimeInterval,
        alternateURLs: [URL],
        range: HTTPByteRange,
        headers: [String: String],
        responseHeader: Data,
        sink: any HLSRangeOutputSink,
        cacheLimit: Int64,
        startupChunkSize: Int = 32 * 1024,
        transform: HLSMediaSegmentTransform? = nil,
        closesConnection: Bool = true,
        hedgeDelayNanoseconds: UInt64,
        transferSnapshot: HLSPlaybackTransferSnapshot = .startupDefault,
        environment: PlaybackEnvironment = .current,
        paceMeter: HLSTransferPaceMeter = .shared,
        transport: any HLSRemoteRangeTransport = HLSRemoteRangeSystemTransport.shared,
        stallCheckIntervalNanoseconds: UInt64 = 200_000_000,
        stallTimeoutOverrideSeconds: TimeInterval? = nil,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil,
        onFirstChunkSent: (@Sendable (Int) async -> Void)? = nil
    ) async throws -> StreamResult {
        let dedupAlternates = alternateURLs.removingDuplicates().filter { $0 != prefetchedURL }
        guard !dedupAlternates.isEmpty else {
            let handoffTransport = HLSStartupPrefetchedLegTransport(
                initialStream: prefetchedStream, fallbackTransport: transport)
            return try await streamResilient(
                range: range, from: prefetchedURL, fallbackURLs: [], headers: headers, responseHeader: responseHeader,
                sink: sink, cacheLimit: cacheLimit, startupChunkSize: startupChunkSize, transform: transform,
                closesConnection: closesConnection, transferSnapshot: transferSnapshot, environment: environment,
                paceMeter: paceMeter, transport: handoffTransport,
                stallCheckIntervalNanoseconds: stallCheckIntervalNanoseconds,
                stallTimeoutOverrideSeconds: stallTimeoutOverrideSeconds, initialLegStartedAt: prefetchedStartedAt,
                onFirstByteReceived: onFirstByteReceived, onFirstChunkSent: onFirstChunkSent)
        }

        let alreadyElapsedNs = UInt64(max((CACurrentMediaTime() - prefetchedStartedAt) * 1_000_000_000, 0))
        let remainingHedgeNs = hedgeDelayNanoseconds > alreadyElapsedNs ? (hedgeDelayNanoseconds - alreadyElapsedNs) : 0
        let allURLs = ([prefetchedURL] + dedupAlternates).removingDuplicates()

        let winner: HLSRemoteRangeTransportPreparedCandidate = try await withThrowingTaskGroup(
            of: Result<HLSRemoteRangeTransportPreparedCandidate, Error>.self
        ) { group in
            group.addTask(priority: .userInitiated) {
                do {
                    return .success(
                        try await prepareTransportCandidate(
                            stream: prefetchedStream, url: prefetchedURL, sourceIndex: 0,
                            startedAt: prefetchedStartedAt, range: range, cacheLimit: cacheLimit,
                            startupChunkSize: startupChunkSize, transform: transform))
                } catch {
                    return .failure(error)
                }
            }
            for (offset, altURL) in dedupAlternates.enumerated() {
                let candidateIndex = offset + 1
                let delay = remainingHedgeNs + UInt64(offset) * 40_000_000
                group.addTask(priority: .userInitiated) {
                    do {
                        if delay > 0 { try await Task.sleep(nanoseconds: delay) }
                        try Task.checkCancellation()
                        let startedAt = CACurrentMediaTime()
                        let stream = transport.start(
                            request: makeRangeRequest(url: altURL, range: range, headers: headers))
                        return .success(
                            try await prepareTransportCandidate(
                                stream: stream, url: altURL, sourceIndex: candidateIndex, startedAt: startedAt,
                                range: range, cacheLimit: cacheLimit, startupChunkSize: startupChunkSize,
                                transform: transform))
                    } catch {
                        return .failure(error)
                    }
                }
            }
            var lastError: Error?
            while let outcome = try await group.next() {
                switch outcome {
                case .success(let candidate):
                    group.cancelAll()
                    return candidate
                case .failure(let error):
                    lastError = error
                }
            }
            throw lastError ?? PlayerEngineError.unsupportedMedia
        }

        if winner.firstByteCount > 0 {
            onFirstByteReceived?(
                winner.sourceURL, winner.firstByteCount, winner.firstByteElapsedMilliseconds, winner.firstByteAt)
        }
        let remainingAlternates = allURLs.filter { $0 != winner.sourceURL }
        let preStalledURLs: [URL] = winner.sourceIndex > 0 ? [prefetchedURL] : []
        return try await finishTransportCandidate(
            winner, alternateURLs: remainingAlternates, preStalledURLs: preStalledURLs, headers: headers,
            responseHeader: responseHeader, sink: sink, closesConnection: closesConnection,
            transferSnapshot: transferSnapshot, environment: environment, paceMeter: paceMeter, transport: transport,
            stallCheckIntervalNanoseconds: stallCheckIntervalNanoseconds,
            stallTimeoutOverrideSeconds: stallTimeoutOverrideSeconds, onFirstChunkSent: onFirstChunkSent)
    }

    private nonisolated static func prepareTransportCandidate(
        stream: any HLSRemoteRangeTransportStream, url: URL, sourceIndex: Int, startedAt: CFTimeInterval,
        range: HTTPByteRange, cacheLimit: Int64, startupChunkSize: Int, transform: HLSMediaSegmentTransform?
    ) async throws -> HLSRemoteRangeTransportPreparedCandidate {
        do {
            let response: URLResponse = try await withTaskCancellationHandler {
                do {
                    return try await stream.response()
                } catch let error as URLError {
                    throw HLSBridgeRemoteFailure.urlSession(error, url: url, range: range)
                }
            } onCancel: {
                stream.cancel()
            }
            try HLSRemoteRangeResponseValidator.validate(response, requestedRange: range, url: url)
            let candidate = HLSRemoteRangeTransportPreparedCandidate(
                sourceURL: url, sourceIndex: sourceIndex, startedAt: startedAt, stream: stream,
                cacheCollector: VideoRangeStreamCacheCollector(range: range, cacheLimit: cacheLimit), range: range,
                startupChunkSize: startupChunkSize, transform: transform)
            try await withTaskCancellationHandler {
                try await candidate.prepareFirstChunk()
            } onCancel: {
                stream.cancel()
            }
            return candidate
        } catch {
            stream.cancel()
            throw error
        }
    }

    private nonisolated static func finishTransportCandidate(
        _ candidate: HLSRemoteRangeTransportPreparedCandidate, alternateURLs: [URL], preStalledURLs: [URL],
        headers: [String: String], responseHeader: Data, sink: any HLSRangeOutputSink, closesConnection: Bool,
        transferSnapshot: HLSPlaybackTransferSnapshot, environment: PlaybackEnvironment,
        paceMeter: HLSTransferPaceMeter, transport: any HLSRemoteRangeTransport,
        stallCheckIntervalNanoseconds: UInt64, stallTimeoutOverrideSeconds: TimeInterval?,
        onFirstChunkSent: (@Sendable (Int) async -> Void)?
    ) async throws -> StreamResult {
        var didStartResponse = false
        var totalBodyBytesSent: Int64 = 0
        let overallStart = CACurrentMediaTime()
        let effectiveLegStart = candidate.startedAt
        let watchdogState = LegWatchdogState(startedAt: overallStart)
        watchdogState.recordBytes(candidate.firstOutboundChunk.count, at: overallStart)
        let hasAlternateSource = !alternateURLs.isEmpty
        let stallTimeout = stallTimeoutOverrideSeconds
            ?? paceMeter.midStreamStallTimeoutSeconds(
                rangeLength: candidate.range.length, hasAlternateSource: hasAlternateSource,
                snapshot: transferSnapshot, environment: environment)
        let watchdogTask = Task(priority: .utility) {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: stallCheckIntervalNanoseconds)
                if Task.isCancelled { return }
                let now = CACurrentMediaTime()
                let state = watchdogState.snapshot()
                if now - state.lastActivityAt >= stallTimeout {
                    if watchdogState.triggerIfUnset(.stall(stallTimeout)) { candidate.stream.cancel() }
                    return
                }
                if hasAlternateSource,
                    paceMeter.shouldSwitchForMidStreamSlowdown(
                        receivedBytes: state.legBytesReceived, totalBytes: candidate.range.length,
                        elapsedSeconds: max(now - effectiveLegStart, 0.001), snapshot: transferSnapshot,
                        hasAlternateSource: true, environment: environment)
                {
                    if watchdogState.triggerIfUnset(.slowdown) { candidate.stream.cancel() }
                    return
                }
            }
        }
        defer { watchdogTask.cancel() }

        var pendingChunk = Data()
        pendingChunk.reserveCapacity(candidate.startupChunkSize)
        var initialError: Error?

        do {
            try await withTaskCancellationHandler {
                try await writeToSink(responseHeader, sink: sink)
                didStartResponse = true
                try await writeToSink(candidate.firstOutboundChunk, sink: sink)
                totalBodyBytesSent += Int64(candidate.firstOutboundChunk.count)
                await onFirstChunkSent?(candidate.firstOutboundChunk.count)
                let chunkSize = candidate.startupChunkSize
                if totalBodyBytesSent < candidate.range.length {
                    while let rawData = try await candidate.nextChunk() {
                        try Task.checkCancellation()
                        guard !rawData.isEmpty else { continue }
                        let remainingAllowed = candidate.range.length - totalBodyBytesSent - Int64(pendingChunk.count)
                        if remainingAllowed <= 0 { break }
                        let data: Data = rawData.count > Int(remainingAllowed)
                            ? Data(rawData.prefix(Int(remainingAllowed))) : rawData
                        watchdogState.recordBytes(data.count, at: CACurrentMediaTime())
                        pendingChunk.append(data)
                        if pendingChunk.count >= chunkSize,
                            let outboundChunk = resolveOutboundChunk(
                                pendingChunk, transform: candidate.transform,
                                didApplyTransform: &candidate.didApplyTransform, allowIncomplete: false)
                        {
                            try await flushPendingChunk(
                                outbound: outboundChunk, pendingChunk: &pendingChunk, sink: sink,
                                cache: candidate.cacheCollector, totalBodyBytesSent: &totalBodyBytesSent)
                        }
                    }
                    if !pendingChunk.isEmpty,
                        let outboundChunk = resolveOutboundChunk(
                            pendingChunk, transform: candidate.transform,
                            didApplyTransform: &candidate.didApplyTransform, allowIncomplete: true)
                    {
                        try await flushPendingChunk(
                            outbound: outboundChunk, pendingChunk: &pendingChunk, sink: sink,
                            cache: candidate.cacheCollector, totalBodyBytesSent: &totalBodyBytesSent)
                    }
                }
                if let trigger = watchdogState.currentTrigger() {
                    initialError = watchdogFailure(trigger, url: candidate.sourceURL, range: candidate.range)
                } else if totalBodyBytesSent < candidate.range.length {
                    initialError = HLSBridgeRemoteFailure.truncatedResponse(
                        url: candidate.sourceURL, range: candidate.range, receivedBytes: totalBodyBytesSent)
                }
            } onCancel: {
                candidate.stream.cancel()
            }
        } catch let localError as HLSRangeLocalConnectionError {
            candidate.stream.cancel()
            candidate.cacheCollector?.cancel()
            sink.close()
            throw HLSRangeStreamError.responseAlreadyStarted(localError.underlying)
        } catch let cacheError as StreamCacheAppendError {
            candidate.stream.cancel()
            candidate.cacheCollector?.cancel()
            sink.close()
            throw HLSRangeStreamError.responseAlreadyStarted(cacheError.underlying)
        } catch {
            if let trigger = watchdogState.currentTrigger() {
                initialError = watchdogFailure(trigger, url: candidate.sourceURL, range: candidate.range)
            } else {
                initialError = error
            }
        }

        watchdogTask.cancel()
        if let initialError {
            candidate.stream.cancel()
            if !Task.isCancelled && !isCancellationError(initialError) && didStartResponse && !pendingChunk.isEmpty
                && (candidate.transform == nil || candidate.didApplyTransform)
            {
                do {
                    try await flushPendingChunk(
                        outbound: pendingChunk, pendingChunk: &pendingChunk, sink: sink,
                        cache: candidate.cacheCollector, totalBodyBytesSent: &totalBodyBytesSent)
                } catch let cacheError as StreamCacheAppendError {
                    candidate.cacheCollector?.cancel()
                    sink.close()
                    throw HLSRangeStreamError.responseAlreadyStarted(cacheError.underlying)
                } catch {
                    candidate.cacheCollector?.cancel()
                    sink.close()
                    throw HLSRangeStreamError.responseAlreadyStarted(error)
                }
            }
            let canResume = HLSMidStreamResumePolicy.canResumeMidStream(
                didStartResponse: didStartResponse, totalBodyBytesSent: totalBodyBytesSent,
                expectedLength: candidate.range.length, transform: candidate.transform,
                didApplyTransform: candidate.didApplyTransform, resumeCount: 0,
                elapsedSinceStart: CACurrentMediaTime() - overallStart, hasAlternateSource: hasAlternateSource,
                isLocalConnectionError: false, error: initialError)
            guard canResume,
                let remainingRange = HLSMidStreamResumePolicy.remainingRange(
                    originalRange: candidate.range, sentBytes: totalBodyBytesSent)
            else {
                candidate.cacheCollector?.cancel()
                if didStartResponse {
                    sink.close()
                    throw HLSRangeStreamError.responseAlreadyStarted(initialError)
                }
                throw initialError
            }
            let continuationURLs = alternateURLs.isEmpty ? [candidate.sourceURL] : (alternateURLs + [candidate.sourceURL])
            var resumeCount = 1
            var stalledURLs = preStalledURLs + [candidate.sourceURL]
            var activeIndex = 0
            var lastLegBytes: Int64 = 0
            var activeRemaining = remainingRange
            while true {
                try Task.checkCancellation()
                let currentURL = continuationURLs[activeIndex]
                let legStart = CACurrentMediaTime()
                let legStream = transport.start(
                    request: makeRangeRequest(url: currentURL, range: activeRemaining, headers: headers))
                let legWatchdog = LegWatchdogState(startedAt: legStart)
                let legTimeout = stallTimeoutOverrideSeconds
                    ?? paceMeter.midStreamStallTimeoutSeconds(
                        rangeLength: activeRemaining.length, hasAlternateSource: continuationURLs.count > 1,
                        snapshot: transferSnapshot, environment: environment)
                let legWatchdogTask = Task(priority: .utility) {
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: stallCheckIntervalNanoseconds)
                        if Task.isCancelled { return }
                        if CACurrentMediaTime() - legWatchdog.snapshot().lastActivityAt >= legTimeout {
                            if legWatchdog.triggerIfUnset(.stall(legTimeout)) { legStream.cancel() }
                            return
                        }
                    }
                }
                var leg = ContinuationBuffer(length: activeRemaining.length, chunkSize: candidate.startupChunkSize)
                let legErr: Error? = await withTaskCancellationHandler {
                    defer {
                        legWatchdogTask.cancel()
                        legStream.cancel()
                    }
                    do {
                        let response = try await legStream.response()
                        try HLSRemoteRangeResponseValidator.validate(
                            response, requestedRange: activeRemaining, url: currentURL)
                        legWatchdog.recordBytes(0, at: CACurrentMediaTime())
                        try await leg.consume(legStream.chunks, sink: sink, cache: candidate.cacheCollector) { count in
                            legWatchdog.recordBytes(count, at: CACurrentMediaTime())
                        }
                        if let trigger = legWatchdog.currentTrigger() {
                            throw watchdogFailure(trigger, url: currentURL, range: activeRemaining)
                        }
                        if leg.sentBytes < activeRemaining.length {
                            throw HLSBridgeRemoteFailure.truncatedResponse(
                                url: currentURL, range: activeRemaining, receivedBytes: leg.receivedBytes)
                        }
                        return nil
                    } catch {
                        if let trigger = legWatchdog.currentTrigger(), !(error is HLSRangeLocalConnectionError) {
                            return watchdogFailure(trigger, url: currentURL, range: activeRemaining)
                        }
                        return error
                    }
                } onCancel: {
                    legStream.cancel()
                }
                lastLegBytes = leg.receivedBytes
                guard let legErr else {
                    totalBodyBytesSent += leg.sentBytes
                    paceMeter.recordTransfer(
                        bytes: lastLegBytes, elapsedMilliseconds: max((CACurrentMediaTime() - legStart) * 1_000, 0))
                    break
                }
                if let localError = legErr as? HLSRangeLocalConnectionError {
                    candidate.cacheCollector?.cancel()
                    sink.close()
                    throw HLSRangeStreamError.responseAlreadyStarted(localError.underlying)
                }
                do {
                    try await leg.flush(to: sink, cache: candidate.cacheCollector)
                    totalBodyBytesSent += leg.sentBytes
                } catch {
                    candidate.cacheCollector?.cancel()
                    sink.close()
                    throw HLSRangeStreamError.responseAlreadyStarted(error)
                }
                guard HLSMidStreamResumePolicy.canResumeMidStream(
                    didStartResponse: true, totalBodyBytesSent: totalBodyBytesSent,
                    expectedLength: candidate.range.length, transform: candidate.transform,
                    didApplyTransform: candidate.didApplyTransform, resumeCount: resumeCount,
                    elapsedSinceStart: CACurrentMediaTime() - overallStart,
                    hasAlternateSource: continuationURLs.count > 1, isLocalConnectionError: false, error: legErr),
                    let nextRange = HLSMidStreamResumePolicy.remainingRange(
                        originalRange: candidate.range, sentBytes: totalBodyBytesSent)
                else {
                    candidate.cacheCollector?.cancel()
                    sink.close()
                    throw HLSRangeStreamError.responseAlreadyStarted(legErr)
                }
                stalledURLs.append(currentURL)
                resumeCount += 1
                activeIndex = (activeIndex + 1) % continuationURLs.count
                activeRemaining = nextRange
            }
            let keptConnectionAlive = !closesConnection && totalBodyBytesSent == candidate.range.length
            if !keptConnectionAlive { sink.close() }
            return StreamResult(
                cachePayload: try candidate.cacheCollector?.finish(), keptConnectionAlive: keptConnectionAlive,
                bytesReceived: Int(clamping: totalBodyBytesSent), finalSourceURL: continuationURLs[activeIndex],
                resumedCount: resumeCount, stalledURLs: stalledURLs, finalLegBytes: lastLegBytes)
        }

        let elapsedMs = max((CACurrentMediaTime() - effectiveLegStart) * 1_000, 0)
        paceMeter.recordTransfer(bytes: totalBodyBytesSent, elapsedMilliseconds: elapsedMs)
        let keptConnectionAlive = !closesConnection && totalBodyBytesSent == candidate.range.length
        if !keptConnectionAlive { sink.close() }
        return StreamResult(
            cachePayload: try candidate.cacheCollector?.finish(), keptConnectionAlive: keptConnectionAlive,
            bytesReceived: Int(clamping: totalBodyBytesSent), finalSourceURL: candidate.sourceURL,
            resumedCount: 0, stalledURLs: preStalledURLs, finalLegBytes: totalBodyBytesSent)
    }

    nonisolated static func streamHedged(
        range: HTTPByteRange, from urls: [URL], headers: [String: String], responseHeader: Data,
        connection: NWConnection, cacheLimit: Int64, startupChunkSize: Int = 32 * 1024,
        transform: HLSMediaSegmentTransform? = nil, closesConnection: Bool = true, hedgeDelayNanoseconds: UInt64,
        transferSnapshot: HLSPlaybackTransferSnapshot = .startupDefault,
        environment: PlaybackEnvironment = .current,
        paceMeter: HLSTransferPaceMeter = .shared,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil,
        onFirstChunkSent: (@Sendable (Int) async -> Void)? = nil) async throws -> HedgedStreamResult {
        let sourceURLs = urls.removingDuplicates()
        guard let firstURL = sourceURLs.first else { throw PlayerEngineError.unsupportedMedia }
        guard sourceURLs.count > 1 else {
            let start = CACurrentMediaTime()
            let result = try await stream(
                range: range, from: firstURL, headers: headers, responseHeader: responseHeader, connection: connection,
                cacheLimit: cacheLimit, startupChunkSize: startupChunkSize, transform: transform,
                closesConnection: closesConnection, transferSnapshot: transferSnapshot, environment: environment,
                paceMeter: paceMeter, onFirstByteReceived: onFirstByteReceived, onFirstChunkSent: onFirstChunkSent)
            return HedgedStreamResult(sourceURL: result.finalSourceURL, sourceIndex: 0, cachePayload: result.cachePayload,
                keptConnectionAlive: result.keptConnectionAlive, bytesReceived: result.bytesReceived,
                firstChunkElapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: start),
                resumedCount: result.resumedCount, stalledURLs: result.stalledURLs,
                finalLegBytes: result.finalLegBytes)
        }
        let candidate = try await withThrowingTaskGroup(of: Result<HLSRemoteRangePreparedCandidate, Error>.self
        ) { group -> HLSRemoteRangePreparedCandidate in
            for (index, url) in sourceURLs.enumerated() {
                group.addTask(priority: .userInitiated) {
                    do {
                        if index > 0 {
                            try await Task.sleep(nanoseconds: hedgeDelayNanoseconds + UInt64(index - 1) * 40_000_000)
                        }
                        try Task.checkCancellation()
                        return .success(try await prepareCandidate(
                                range: range, url: url, sourceIndex: index, headers: headers, cacheLimit: cacheLimit,
                                startupChunkSize: startupChunkSize, transform: transform))
                    } catch { return .failure(error) }
                }
            }
            var lastError: Error?
            while let candidateResult = try await group.next() {
                switch candidateResult {
                case .success(let winner):
                    group.cancelAll()
                    return winner
                case .failure(let error):
                    lastError = error
                }
            }
            throw lastError ?? PlayerEngineError.unsupportedMedia
        }
        #if DEBUG
            onFirstByteReceived?(
                candidate.sourceURL, candidate.firstByteCount, candidate.firstByteElapsedMilliseconds,
                candidate.firstByteAt)
        #endif
        let alternateURLs = sourceURLs.filter { $0 != candidate.sourceURL }
        let payload = try await finishCandidate(
            candidate, alternateURLs: alternateURLs, headers: headers, responseHeader: responseHeader,
            sink: NWConnectionRangeSink(connection: connection), closesConnection: closesConnection,
            transferSnapshot: transferSnapshot, environment: environment, paceMeter: paceMeter,
            onFirstChunkSent: onFirstChunkSent)
        return HedgedStreamResult(
            sourceURL: payload.finalSourceURL, sourceIndex: candidate.sourceIndex,
            cachePayload: payload.cachePayload, keptConnectionAlive: payload.keptConnectionAlive,
            bytesReceived: payload.bytesReceived,
            firstChunkElapsedMilliseconds: candidate.firstChunkElapsedMilliseconds,
            resumedCount: payload.resumedCount, stalledURLs: payload.stalledURLs,
            finalLegBytes: payload.finalLegBytes)
    }
    nonisolated static func resolveOutboundChunk(
        _ chunk: Data, transform: HLSMediaSegmentTransform?, didApplyTransform: inout Bool, allowIncomplete: Bool
    ) -> Data? {
        guard let transform, !didApplyTransform else { return chunk }
        let transformResult = transform.applyResult(to: chunk)
        guard transformResult.didNormalizeTiming || allowIncomplete else { return nil }
        didApplyTransform = true
        return transformResult.data
    }
    private nonisolated static func prepareCandidate(
        range: HTTPByteRange, url: URL, sourceIndex: Int, headers: [String: String], cacheLimit: Int64,
        startupChunkSize: Int, transform: HLSMediaSegmentTransform?) async throws -> HLSRemoteRangePreparedCandidate {
        let request = makeRangeRequest(url: url, range: range, headers: headers)
        let requestStart = CACurrentMediaTime()
        let stream = HLSRemoteRangeStreamingSession.shared.start(request: request)
        do {
            let response: URLResponse
            do {
                response = try await withTaskCancellationHandler {
                    try await stream.handler.response()
                } onCancel: {
                    HLSRemoteRangeStreamingSession.shared.cancel(task: stream.task, handler: stream.handler)
                }
            } catch let error as URLError { throw HLSBridgeRemoteFailure.urlSession(error, url: url, range: range) }
            try HLSRemoteRangeResponseValidator.validate(response, requestedRange: range, url: url)
            let candidate = HLSRemoteRangePreparedCandidate(
                sourceURL: url, sourceIndex: sourceIndex, task: stream.task, handler: stream.handler,
                cacheCollector: VideoRangeStreamCacheCollector(range: range, cacheLimit: cacheLimit), range: range)
            try await withTaskCancellationHandler {
                try await candidate.prepareFirstChunk(
                    startupChunkSize: startupChunkSize, transform: transform, startedAt: requestStart)
            } onCancel: {
                HLSRemoteRangeStreamingSession.shared.cancel(task: stream.task, handler: stream.handler)
            }
            return candidate
        } catch {
            HLSRemoteRangeStreamingSession.shared.cancel(task: stream.task, handler: stream.handler)
            throw error
        }
    }
    private nonisolated static func finishCandidate(
        _ candidate: HLSRemoteRangePreparedCandidate, alternateURLs: [URL], headers: [String: String],
        responseHeader: Data, sink: any HLSRangeOutputSink, closesConnection: Bool,
        transferSnapshot: HLSPlaybackTransferSnapshot, environment: PlaybackEnvironment,
        paceMeter: HLSTransferPaceMeter,
        onFirstChunkSent: (@Sendable (Int) async -> Void)?) async throws -> StreamResult {
        var didStartResponse = false
        var totalBodyBytesSent: Int64 = 0
        let overallStart = CACurrentMediaTime()
        let watchdogState = LegWatchdogState(startedAt: overallStart)
        watchdogState.recordBytes(candidate.firstOutboundChunk.count, at: overallStart)
        let hasAlternateSource = !alternateURLs.isEmpty
        let stallTimeout = paceMeter.midStreamStallTimeoutSeconds(
            rangeLength: candidate.range.length, hasAlternateSource: hasAlternateSource,
            snapshot: transferSnapshot, environment: environment)
        let watchdogTask = Task(priority: .utility) {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if Task.isCancelled { return }
                let now = CACurrentMediaTime()
                let state = watchdogState.snapshot()
                if now - state.lastActivityAt >= stallTimeout {
                    if watchdogState.triggerIfUnset(.stall(stallTimeout)) {
                        HLSRemoteRangeStreamingSession.shared.cancel(task: candidate.task, handler: candidate.handler)
                    }
                    return
                }
                if hasAlternateSource,
                    paceMeter.shouldSwitchForMidStreamSlowdown(
                        receivedBytes: state.legBytesReceived,
                        totalBytes: candidate.range.length,
                        elapsedSeconds: max(now - overallStart, 0.001),
                        snapshot: transferSnapshot,
                        hasAlternateSource: true,
                        environment: environment)
                {
                    if watchdogState.triggerIfUnset(.slowdown) {
                        HLSRemoteRangeStreamingSession.shared.cancel(task: candidate.task, handler: candidate.handler)
                    }
                    return
                }
            }
        }
        defer { watchdogTask.cancel() }

        var pendingChunk = Data()
        pendingChunk.reserveCapacity(candidate.startupChunkSize)
        var initialError: Error?

        do {
            try await withTaskCancellationHandler {
                try await writeToSink(responseHeader, sink: sink)
                didStartResponse = true
                try await writeToSink(candidate.firstOutboundChunk, sink: sink)
                totalBodyBytesSent += Int64(candidate.firstOutboundChunk.count)
                await onFirstChunkSent?(candidate.firstOutboundChunk.count)
                let chunkSize = candidate.startupChunkSize
                if totalBodyBytesSent < candidate.range.length {
                    while let rawData = try await candidate.nextChunk() {
                        try Task.checkCancellation()
                        guard !rawData.isEmpty else { continue }
                        let remainingAllowed = candidate.range.length - totalBodyBytesSent - Int64(pendingChunk.count)
                        if remainingAllowed <= 0 { break }
                        let data: Data = rawData.count > Int(remainingAllowed)
                            ? Data(rawData.prefix(Int(remainingAllowed)))
                            : rawData
                        watchdogState.recordBytes(data.count, at: CACurrentMediaTime())
                        pendingChunk.append(data)
                        if pendingChunk.count >= chunkSize, let outboundChunk = resolveOutboundChunk(
                                pendingChunk, transform: candidate.transform,
                                didApplyTransform: &candidate.didApplyTransform, allowIncomplete: false) {
                            try await flushPendingChunk(
                                outbound: outboundChunk, pendingChunk: &pendingChunk, sink: sink,
                                cache: candidate.cacheCollector, totalBodyBytesSent: &totalBodyBytesSent)
                        }
                    }
                    if !pendingChunk.isEmpty, let outboundChunk = resolveOutboundChunk(
                            pendingChunk, transform: candidate.transform,
                            didApplyTransform: &candidate.didApplyTransform, allowIncomplete: true) {
                        try await flushPendingChunk(
                            outbound: outboundChunk, pendingChunk: &pendingChunk, sink: sink,
                            cache: candidate.cacheCollector, totalBodyBytesSent: &totalBodyBytesSent)
                    }
                }
                if let trigger = watchdogState.currentTrigger() {
                    initialError = watchdogFailure(trigger, url: candidate.sourceURL, range: candidate.range)
                } else if totalBodyBytesSent < candidate.range.length {
                    initialError = HLSBridgeRemoteFailure.truncatedResponse(
                        url: candidate.sourceURL, range: candidate.range, receivedBytes: totalBodyBytesSent)
                }
            } onCancel: {
                HLSRemoteRangeStreamingSession.shared.cancel(task: candidate.task, handler: candidate.handler)
            }
        } catch let localError as HLSRangeLocalConnectionError {
            HLSRemoteRangeStreamingSession.shared.cancel(task: candidate.task, handler: candidate.handler)
            candidate.cacheCollector?.cancel()
            sink.close()
            throw HLSRangeStreamError.responseAlreadyStarted(localError.underlying)
        } catch let cacheError as StreamCacheAppendError {
            HLSRemoteRangeStreamingSession.shared.cancel(task: candidate.task, handler: candidate.handler)
            candidate.cacheCollector?.cancel()
            sink.close()
            throw HLSRangeStreamError.responseAlreadyStarted(cacheError.underlying)
        } catch {
            if let trigger = watchdogState.currentTrigger() {
                initialError = watchdogFailure(trigger, url: candidate.sourceURL, range: candidate.range)
            } else {
                initialError = error
            }
        }

        watchdogTask.cancel()

        guard let initialError else {
            let elapsedMs = max((CACurrentMediaTime() - overallStart) * 1_000, 0)
            paceMeter.recordTransfer(bytes: totalBodyBytesSent, elapsedMilliseconds: elapsedMs)
            let keptConnectionAlive = !closesConnection && totalBodyBytesSent == candidate.range.length
            if !keptConnectionAlive { sink.close() }
            return StreamResult(
                cachePayload: try candidate.cacheCollector?.finish(),
                keptConnectionAlive: keptConnectionAlive,
                bytesReceived: Int(clamping: totalBodyBytesSent),
                finalSourceURL: candidate.sourceURL,
                resumedCount: 0,
                stalledURLs: [],
                finalLegBytes: totalBodyBytesSent)
        }

        HLSRemoteRangeStreamingSession.shared.cancel(task: candidate.task, handler: candidate.handler)

        // Flush any valid contiguous buffered bytes before transparent Range continuation.
        if !Task.isCancelled && !isCancellationError(initialError) && didStartResponse && !pendingChunk.isEmpty
            && (candidate.transform == nil || candidate.didApplyTransform)
        {
            do {
                try await flushPendingChunk(
                    outbound: pendingChunk, pendingChunk: &pendingChunk, sink: sink,
                    cache: candidate.cacheCollector, totalBodyBytesSent: &totalBodyBytesSent)
            } catch let localError as HLSRangeLocalConnectionError {
                candidate.cacheCollector?.cancel()
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(localError.underlying)
            } catch let cacheError as StreamCacheAppendError {
                candidate.cacheCollector?.cancel()
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(cacheError.underlying)
            } catch {
                candidate.cacheCollector?.cancel()
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(error)
            }
        }

        let canResume = HLSMidStreamResumePolicy.canResumeMidStream(
            didStartResponse: didStartResponse,
            totalBodyBytesSent: totalBodyBytesSent,
            expectedLength: candidate.range.length,
            transform: candidate.transform,
            didApplyTransform: candidate.didApplyTransform,
            resumeCount: 0,
            elapsedSinceStart: CACurrentMediaTime() - overallStart,
            hasAlternateSource: hasAlternateSource,
            isLocalConnectionError: false,
            error: initialError)

        guard canResume,
            let remainingRange = HLSMidStreamResumePolicy.remainingRange(
                originalRange: candidate.range, sentBytes: totalBodyBytesSent)
        else {
            candidate.cacheCollector?.cancel()
            if didStartResponse {
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(initialError)
            }
            throw initialError
        }

        // Transparently continue the remaining tail onto the same open NWConnection & cacheCollector.
        let continuationURLs = alternateURLs.isEmpty ? [candidate.sourceURL] : (alternateURLs + [candidate.sourceURL])
        var resumeCount = 1
        var stalledURLs: [URL] = [candidate.sourceURL]
        var activeIndex = 0
        var lastLegBytes: Int64 = 0
        var activeRemaining = remainingRange

        while true {
            try Task.checkCancellation()
            let currentURL = continuationURLs[activeIndex]
            let legStart = CACurrentMediaTime()
            let legStream = HLSRemoteRangeSystemTransport.shared.start(
                request: makeRangeRequest(url: currentURL, range: activeRemaining, headers: headers))
            let legWatchdog = LegWatchdogState(startedAt: legStart)
            let legTimeout = paceMeter.midStreamStallTimeoutSeconds(
                rangeLength: activeRemaining.length, hasAlternateSource: continuationURLs.count > 1,
                snapshot: transferSnapshot, environment: environment)
            let legWatchdogTask = Task(priority: .utility) {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    if Task.isCancelled { return }
                    if CACurrentMediaTime() - legWatchdog.snapshot().lastActivityAt >= legTimeout {
                        if legWatchdog.triggerIfUnset(.stall(legTimeout)) { legStream.cancel() }
                        return
                    }
                }
            }

            var leg = ContinuationBuffer(length: activeRemaining.length, chunkSize: candidate.startupChunkSize)
            let legErr: Error? = await withTaskCancellationHandler {
                defer {
                    legWatchdogTask.cancel()
                    legStream.cancel()
                }
                do {
                    let response = try await legStream.response()
                    try HLSRemoteRangeResponseValidator.validate(response, requestedRange: activeRemaining, url: currentURL)
                    legWatchdog.recordBytes(0, at: CACurrentMediaTime())
                    try await leg.consume(legStream.chunks, sink: sink, cache: candidate.cacheCollector) { count in
                        legWatchdog.recordBytes(count, at: CACurrentMediaTime())
                    }
                    if let trigger = legWatchdog.currentTrigger() {
                        throw watchdogFailure(trigger, url: currentURL, range: activeRemaining)
                    }
                    if leg.sentBytes < activeRemaining.length {
                        throw HLSBridgeRemoteFailure.truncatedResponse(
                            url: currentURL, range: activeRemaining, receivedBytes: leg.receivedBytes)
                    }
                    return nil
                } catch {
                    if let trigger = legWatchdog.currentTrigger(), !(error is HLSRangeLocalConnectionError) {
                        return watchdogFailure(trigger, url: currentURL, range: activeRemaining)
                    }
                    return error
                }
            } onCancel: {
                legStream.cancel()
            }

            lastLegBytes = leg.receivedBytes
            guard let legErr else {
                totalBodyBytesSent += leg.sentBytes
                let legElapsedMs = max((CACurrentMediaTime() - legStart) * 1_000, 0)
                paceMeter.recordTransfer(bytes: lastLegBytes, elapsedMilliseconds: legElapsedMs)
                break
            }

            if let localError = legErr as? HLSRangeLocalConnectionError {
                candidate.cacheCollector?.cancel()
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(localError.underlying)
            }
            do {
                try await leg.flush(to: sink, cache: candidate.cacheCollector)
                totalBodyBytesSent += leg.sentBytes
            } catch {
                candidate.cacheCollector?.cancel()
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(error)
            }
            guard HLSMidStreamResumePolicy.canResumeMidStream(
                didStartResponse: true, totalBodyBytesSent: totalBodyBytesSent, expectedLength: candidate.range.length,
                transform: candidate.transform, didApplyTransform: candidate.didApplyTransform,
                resumeCount: resumeCount, elapsedSinceStart: CACurrentMediaTime() - overallStart,
                hasAlternateSource: continuationURLs.count > 1, isLocalConnectionError: false, error: legErr),
                let nextRange = HLSMidStreamResumePolicy.remainingRange(
                    originalRange: candidate.range, sentBytes: totalBodyBytesSent)
            else {
                candidate.cacheCollector?.cancel()
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(legErr)
            }
            stalledURLs.append(currentURL)
            resumeCount += 1
            activeIndex = (activeIndex + 1) % continuationURLs.count
            activeRemaining = nextRange
        }

        let keptConnectionAlive = !closesConnection && totalBodyBytesSent == candidate.range.length
        if !keptConnectionAlive { sink.close() }
        return StreamResult(
            cachePayload: try candidate.cacheCollector?.finish(),
            keptConnectionAlive: keptConnectionAlive,
            bytesReceived: Int(clamping: totalBodyBytesSent),
            finalSourceURL: continuationURLs[activeIndex],
            resumedCount: resumeCount,
            stalledURLs: stalledURLs,
            finalLegBytes: lastLegBytes)
    }

    /// Head-first bounded parallel multi-chunk Range downloader with strict ordered progressive
    /// delivery onto the local loopback connection. Spreads sub-ranges across distinct CDN URLs,
    /// retries stalled/failed pieces transparently, applies optional in-place `tfdt` normalization
    /// on piece 0, and assembles the full raw segment in `VideoRangeStreamCacheCollector`.
    nonisolated static func streamParallel(
        range: HTTPByteRange, plan: HLSParallelChunkPlan, from urls: [URL], headers: [String: String],
        responseHeader: Data, connection: NWConnection, cacheLimit: Int64,
        transform: HLSMediaSegmentTransform? = nil, closesConnection: Bool = true,
        transferSnapshot: HLSPlaybackTransferSnapshot = .startupDefault,
        environment: PlaybackEnvironment = .current,
        paceMeter: HLSTransferPaceMeter = .shared,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil,
        onFirstChunkSent: (@Sendable (Int) async -> Void)? = nil) async throws -> StreamResult {
        try await streamParallel(
            range: range, plan: plan, from: urls, headers: headers, responseHeader: responseHeader,
            sink: NWConnectionRangeSink(connection: connection), cacheLimit: cacheLimit,
            transform: transform, closesConnection: closesConnection, transferSnapshot: transferSnapshot,
            environment: environment, paceMeter: paceMeter, transport: HLSRemoteRangeSystemTransport.shared,
            onFirstByteReceived: onFirstByteReceived, onFirstChunkSent: onFirstChunkSent)
    }

    nonisolated static func streamParallel(
        range: HTTPByteRange, plan: HLSParallelChunkPlan, from urls: [URL], headers: [String: String],
        responseHeader: Data, sink: any HLSRangeOutputSink, cacheLimit: Int64,
        transform: HLSMediaSegmentTransform? = nil, closesConnection: Bool = true,
        transferSnapshot: HLSPlaybackTransferSnapshot = .startupDefault,
        environment: PlaybackEnvironment = .current,
        paceMeter: HLSTransferPaceMeter = .shared,
        transport: any HLSRemoteRangeTransport = HLSRemoteRangeSystemTransport.shared,
        stallCheckIntervalNanoseconds: UInt64 = 200_000_000,
        stallTimeoutOverrideSeconds: TimeInterval? = nil,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil,
        onFirstChunkSent: (@Sendable (Int) async -> Void)? = nil) async throws -> StreamResult {
        let allURLs = urls.removingDuplicates()
        guard let primaryURL = allURLs.first, !plan.pieces.isEmpty else {
            throw PlayerEngineError.unsupportedMedia
        }

        struct CompletedPiece: Sendable {
            let index: Int
            let data: Data
            let sourceURL: URL
            let stalledURLs: [URL]
            let retries: Int
        }

        let pieces = plan.pieces
        let maxConcurrency = max(1, min(plan.maxConcurrency, pieces.count))
        let cacheCollector = VideoRangeStreamCacheCollector(range: range, cacheLimit: cacheLimit)

        var didStartResponse = false
        var didApplyTransform = false
        var totalBodyBytesSent: Int64 = 0
        var nextToEmit = 0
        var completedByIndex: [Int: Data] = [:]
        var allStalledURLs: [URL] = []
        var totalRetries = 0
        var lastWinnerURL = primaryURL
        var lastLegBytes: Int64 = 0

        do {
            try await withThrowingTaskGroup(of: CompletedPiece.self) { group in
                var nextToSchedule = 0
                func scheduleNext() {
                    guard nextToSchedule < pieces.count else { return }
                    let pieceIndex = nextToSchedule
                    let pieceRange = pieces[pieceIndex]
                    nextToSchedule += 1
                    group.addTask(priority: .userInitiated) {
                        let fetched = try await fetchSingleParallelPiece(
                            pieceIndex: pieceIndex, pieceRange: pieceRange, allURLs: allURLs, headers: headers,
                            transferSnapshot: transferSnapshot, environment: environment, paceMeter: paceMeter,
                            transport: transport, stallCheckIntervalNanoseconds: stallCheckIntervalNanoseconds,
                            stallTimeoutOverrideSeconds: stallTimeoutOverrideSeconds,
                            onFirstByteReceived: pieceIndex == 0 ? onFirstByteReceived : nil)
                        return CompletedPiece(
                            index: pieceIndex, data: fetched.data, sourceURL: fetched.sourceURL,
                            stalledURLs: fetched.stalledURLs, retries: fetched.retries)
                    }
                }

                for _ in 0..<maxConcurrency {
                    scheduleNext()
                }

                while let completed = try await group.next() {
                    try Task.checkCancellation()
                    completedByIndex[completed.index] = completed.data
                    allStalledURLs.append(contentsOf: completed.stalledURLs)
                    totalRetries += completed.retries
                    lastWinnerURL = completed.sourceURL
                    lastLegBytes = Int64(completed.data.count)

                    while let readyRawData = completedByIndex.removeValue(forKey: nextToEmit) {
                        let outboundData: Data
                        if nextToEmit == 0, let transform {
                            guard let normalized = resolveOutboundChunk(
                                readyRawData, transform: transform, didApplyTransform: &didApplyTransform,
                                allowIncomplete: true)
                            else {
                                throw HLSBridgeRemoteFailure.emptyResponse(url: completed.sourceURL, range: range)
                            }
                            outboundData = normalized
                        } else {
                            outboundData = readyRawData
                        }
                        if !didStartResponse {
                            try await writeToSink(responseHeader, sink: sink)
                            didStartResponse = true
                        }
                        try await writeToSink(outboundData, sink: sink)
                        totalBodyBytesSent += Int64(outboundData.count)
                        do {
                            try cacheCollector?.append(readyRawData)
                        } catch {
                            cacheCollector?.cancel()
                            throw error
                        }
                        if nextToEmit == 0 {
                            await onFirstChunkSent?(outboundData.count)
                        }
                        nextToEmit += 1
                    }

                    // Keep sliding window fed while avoiding unbounded out-of-order RAM buffering.
                    while nextToSchedule < pieces.count && completedByIndex.count < maxConcurrency {
                        let inFlight = nextToSchedule - nextToEmit - completedByIndex.count
                        guard inFlight < maxConcurrency else { break }
                        scheduleNext()
                    }
                }
            }
        } catch let localError as HLSRangeLocalConnectionError {
            cacheCollector?.cancel()
            sink.close()
            throw HLSRangeStreamError.responseAlreadyStarted(localError.underlying)
        } catch {
            cacheCollector?.cancel()
            if didStartResponse {
                sink.close()
                throw HLSRangeStreamError.responseAlreadyStarted(error)
            }
            throw error
        }

        guard totalBodyBytesSent == range.length else {
            cacheCollector?.cancel()
            sink.close()
            throw HLSRangeStreamError.responseAlreadyStarted(
                HLSBridgeRemoteFailure.truncatedResponse(
                    url: lastWinnerURL, range: range, receivedBytes: totalBodyBytesSent))
        }

        let keptConnectionAlive = !closesConnection && totalBodyBytesSent == range.length
        if !keptConnectionAlive { sink.close() }
        return StreamResult(
            cachePayload: try cacheCollector?.finish(),
            keptConnectionAlive: keptConnectionAlive,
            bytesReceived: Int(clamping: totalBodyBytesSent),
            finalSourceURL: lastWinnerURL,
            resumedCount: totalRetries,
            stalledURLs: allStalledURLs,
            finalLegBytes: lastLegBytes)
    }

    private nonisolated static func fetchSingleParallelPiece(
        pieceIndex: Int, pieceRange: HTTPByteRange, allURLs: [URL], headers: [String: String],
        transferSnapshot: HLSPlaybackTransferSnapshot, environment: PlaybackEnvironment,
        paceMeter: HLSTransferPaceMeter, transport: any HLSRemoteRangeTransport,
        stallCheckIntervalNanoseconds: UInt64, stallTimeoutOverrideSeconds: TimeInterval?,
        onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)?
    ) async throws -> (data: Data, sourceURL: URL, stalledURLs: [URL], retries: Int) {
        let maxAttempts = 3
        var stalledURLs: [URL] = []
        var lastError: Error?

        for attempt in 0..<maxAttempts {
            try Task.checkCancellation()
            let urlIndex = (pieceIndex + attempt) % allURLs.count
            let currentURL = allURLs[urlIndex]
            let legStart = CACurrentMediaTime()
            let request = makeRangeRequest(url: currentURL, range: pieceRange, headers: headers)
            let legStream = transport.start(request: request)
            let watchdogState = LegWatchdogState(startedAt: legStart)
            let stallTimeout = stallTimeoutOverrideSeconds
                ?? paceMeter.midStreamStallTimeoutSeconds(
                    rangeLength: pieceRange.length, hasAlternateSource: allURLs.count > 1,
                    snapshot: transferSnapshot, environment: environment)

            let watchdogTask = Task(priority: .utility) {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: stallCheckIntervalNanoseconds)
                    if Task.isCancelled { return }
                    if CACurrentMediaTime() - watchdogState.snapshot().lastActivityAt >= stallTimeout {
                        if watchdogState.triggerIfUnset(.stall(stallTimeout)) {
                            legStream.cancel()
                        }
                        return
                    }
                }
            }

            let attemptResult: Result<Data, Error> = await withTaskCancellationHandler {
                defer {
                    watchdogTask.cancel()
                    legStream.cancel()
                }
                do {
                    let response: URLResponse
                    do {
                        response = try await legStream.response()
                    } catch let error as URLError {
                        if let trigger = watchdogState.currentTrigger() {
                            throw watchdogFailure(trigger, url: currentURL, range: pieceRange)
                        }
                        throw HLSBridgeRemoteFailure.urlSession(error, url: currentURL, range: pieceRange)
                    }
                    try HLSRemoteRangeResponseValidator.validate(response, requestedRange: pieceRange, url: currentURL)
                    watchdogState.recordBytes(0, at: CACurrentMediaTime())

                    var buffer = Data()
                    buffer.reserveCapacity(Int(pieceRange.length))
                    var didNotifyFirstByte = false

                    for try await rawData in legStream.chunks {
                        try Task.checkCancellation()
                        guard !rawData.isEmpty else { continue }
                        let remaining = Int(pieceRange.length) - buffer.count
                        if remaining <= 0 { break }
                        let slice = rawData.count > remaining ? Data(rawData.prefix(remaining)) : rawData
                        let now = CACurrentMediaTime()
                        watchdogState.recordBytes(slice.count, at: now)
                        if !didNotifyFirstByte {
                            didNotifyFirstByte = true
                            onFirstByteReceived?(currentURL, slice.count, max((now - legStart) * 1_000, 0), now)
                        }
                        buffer.append(slice)
                    }

                    if let trigger = watchdogState.currentTrigger() {
                        throw watchdogFailure(trigger, url: currentURL, range: pieceRange)
                    }
                    guard Int64(buffer.count) == pieceRange.length else {
                        throw HLSBridgeRemoteFailure.truncatedResponse(
                            url: currentURL, range: pieceRange, receivedBytes: Int64(buffer.count))
                    }
                    return .success(buffer)
                } catch {
                    if let trigger = watchdogState.currentTrigger() {
                        return .failure(watchdogFailure(trigger, url: currentURL, range: pieceRange))
                    }
                    return .failure(error)
                }
            } onCancel: {
                legStream.cancel()
            }

            switch attemptResult {
            case .success(let data):
                let elapsedMs = max((CACurrentMediaTime() - legStart) * 1_000, 0)
                paceMeter.recordTransfer(bytes: Int64(data.count), elapsedMilliseconds: elapsedMs)
                return (data, currentURL, stalledURLs, attempt)
            case .failure(let error):
                if Task.isCancelled || isCancellationError(error) { throw CancellationError() }
                stalledURLs.append(currentURL)
                lastError = error
                if attempt + 1 < maxAttempts {
                    let switched = allURLs.count > 1
                    let delay = HLSMidStreamResumePolicy.retryDelayNanoseconds(
                        resumeAttempt: attempt + 1, switchedSource: switched)
                    if delay > 0 {
                        try await Task.sleep(nanoseconds: delay)
                    }
                }
            }
        }
        throw lastError ?? PlayerEngineError.unsupportedMedia
    }
}
