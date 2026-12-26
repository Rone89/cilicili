import Foundation
import Network
import QuartzCore
import os

nonisolated protocol HLSRemoteRangeTransportStream: Sendable {
    func response() async throws -> URLResponse
    var chunks: AsyncThrowingStream<Data, Error> { get }
    func cancel()
}

nonisolated protocol HLSRemoteRangeTransport: Sendable {
    func start(request: URLRequest) -> any HLSRemoteRangeTransportStream
}

nonisolated protocol HLSRangeOutputSink: Sendable {
    func write(_ data: Data) async throws
    func close()
}

nonisolated struct HLSRangeLocalConnectionError: Error {
    let underlying: Error
}

nonisolated struct NWConnectionRangeSink: HLSRangeOutputSink {
    let connection: NWConnection
    func write(_ data: Data) async throws {
        guard !data.isEmpty else { return }
        try Task.checkCancellation()
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    connection.send(content: data, completion: .contentProcessed { error in
                        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                    })
                }
            } onCancel: {
                connection.cancel()
            }
        } catch {
            throw HLSRangeLocalConnectionError(underlying: error)
        }
    }
    func close() { connection.cancel() }
}

nonisolated private final class HLSRemoteRangeSessionTransportStream: HLSRemoteRangeTransportStream {
    let task: URLSessionDataTask
    let handler: HLSRemoteRangeStreamHandler
    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    init(task: URLSessionDataTask, handler: HLSRemoteRangeStreamHandler) {
        self.task = task
        self.handler = handler
    }
    var chunks: AsyncThrowingStream<Data, Error> { handler.chunks }
    func response() async throws -> URLResponse {
        try await withTaskCancellationHandler {
            try await handler.response()
        } onCancel: {
            cancel()
        }
    }
    func cancel() {
        let shouldCancel = cancelled.withLock { state -> Bool in
            guard !state else { return false }
            state = true
            return true
        }
        guard shouldCancel else { return }
        HLSRemoteRangeStreamingSession.shared.cancel(task: task, handler: handler)
    }
    deinit { cancel() }
}

nonisolated enum HLSStartupStreamingPrefetchPolicy {
    /// Strictly mutually exclusive with `HLSStartupFirstSegmentPrefetchPolicy` (<= 512 KiB)
    /// and matches `LocalHLSProxyServer.shouldStreamRemoteRange` (> 512 KiB video segments).
    static let minimumBytes: Int64 = 512 * 1024 + 1
    static let wifiMaxBytes: Int64 = 8 * 1024 * 1024
    static let cellularMaxBytes: Int64 = 4 * 1024 * 1024
    static let wifiUnclaimedExpiryNanoseconds: UInt64 = 2_500_000_000
    static let cellularUnclaimedExpiryNanoseconds: UInt64 = 1_800_000_000

    static func maxBytes(environment: PlaybackEnvironment = .current) -> Int64 {
        if !environment.shouldPreferConservativePlayback {
            return wifiMaxBytes
        }
        if environment.networkClass == .cellular, !environment.isLowPowerModeEnabled,
            !environment.isThermallyConstrained
        {
            return cellularMaxBytes
        }
        return 0
    }

    static func unclaimedExpiryNanoseconds(environment: PlaybackEnvironment = .current) -> UInt64 {
        environment.networkClass == .cellular ? cellularUnclaimedExpiryNanoseconds : wifiUnclaimedExpiryNanoseconds
    }

    static func shouldPrefetchStreamingFirstSegment(
        range: HTTPByteRange, isVideo: Bool, environment: PlaybackEnvironment = .current
    ) -> Bool {
        guard isVideo else { return false }
        let limit = maxBytes(environment: environment)
        guard limit > 0 else { return false }
        return range.length >= minimumBytes && range.length <= limit
    }
}

nonisolated final class HLSStartupPrefetchedStream: Sendable {
    private enum State: Sendable {
        case active(expiryTask: Task<Void, Never>?)
        case claimed
        case cancelled
    }
    let sourceURL: URL
    let canonicalMediaIdentity: String
    let range: HTTPByteRange
    let startedAt: CFTimeInterval
    let stream: any HLSRemoteRangeTransportStream
    private let stateLock = OSAllocatedUnfairLock<State>(initialState: .cancelled)

    init(
        sourceURL: URL,
        range: HTTPByteRange,
        headers: [String: String],
        unclaimedExpiryNanoseconds: UInt64 = HLSStartupStreamingPrefetchPolicy.wifiUnclaimedExpiryNanoseconds,
        transport: any HLSRemoteRangeTransport = HLSRemoteRangeSystemTransport.shared
    ) {
        self.sourceURL = sourceURL
        self.canonicalMediaIdentity = VideoRangeCache.canonicalMediaIdentity(for: sourceURL)
        self.range = range
        self.startedAt = CACurrentMediaTime()
        let request = HLSRemoteRangeStreamer.makeRangeRequest(url: sourceURL, range: range, headers: headers)
        self.stream = transport.start(request: request)
        stateLock.withLock { $0 = .active(expiryTask: nil) }
        if unclaimedExpiryNanoseconds > 0 {
            let expiryTask = Task.detached(priority: .utility) { [weak self] in
                try? await Task.sleep(nanoseconds: unclaimedExpiryNanoseconds)
                guard !Task.isCancelled else { return }
                self?.cancelIfUnclaimed()
            }
            let shouldCancelTask = stateLock.withLock { state -> Bool in
                if case .active = state {
                    state = .active(expiryTask: expiryTask)
                    return false
                }
                return true
            }
            if shouldCancelTask { expiryTask.cancel() }
        }
    }

    var isClaimed: Bool {
        stateLock.withLock {
            if case .claimed = $0 { return true }
            return false
        }
    }

    var isCancelled: Bool {
        stateLock.withLock {
            if case .cancelled = $0 { return true }
            return false
        }
    }

    func claim(matching requestedRange: HTTPByteRange, canonicalURLs: [URL]) -> Bool {
        guard requestedRange == range else { return false }
        let matchesURL = canonicalURLs.contains { url in
            url == sourceURL || VideoRangeCache.canonicalMediaIdentity(for: url) == canonicalMediaIdentity
        }
        guard matchesURL else { return false }
        let expiryTask = stateLock.withLock { state -> Task<Void, Never>?? in
            guard case .active(let task) = state else { return nil }
            state = .claimed
            return .some(task)
        }
        guard let expiryTask else { return false }
        expiryTask?.cancel()
        return true
    }

    func cancelIfUnclaimed() {
        let action = stateLock.withLock { state -> (shouldCancel: Bool, expiryTask: Task<Void, Never>?) in
            guard case .active(let task) = state else { return (false, nil) }
            state = .cancelled
            return (true, task)
        }
        guard action.shouldCancel else { return }
        action.expiryTask?.cancel()
        stream.cancel()
    }

    deinit { cancelIfUnclaimed() }
}

nonisolated final class HLSStartupPrefetchedStreamSlot: Sendable {
    private let lock = OSAllocatedUnfairLock<HLSStartupPrefetchedStream?>(initialState: nil)

    func install(_ prefetch: HLSStartupPrefetchedStream) {
        let previous = lock.withLock { current -> HLSStartupPrefetchedStream? in
            let old = current
            current = prefetch
            return old
        }
        previous?.cancelIfUnclaimed()
    }

    func claim(range: HTTPByteRange, canonicalURLs: [URL]) -> HLSStartupPrefetchedStream? {
        lock.withLock { current in
            guard let candidate = current else { return nil }
            if candidate.claim(matching: range, canonicalURLs: canonicalURLs) {
                current = nil
                return candidate
            }
            if candidate.isCancelled || candidate.isClaimed {
                current = nil
            }
            return nil
        }
    }

    func cancelIfUnclaimed() {
        let previous = lock.withLock { current -> HLSStartupPrefetchedStream? in
            let old = current
            current = nil
            return old
        }
        previous?.cancelIfUnclaimed()
    }

    deinit { cancelIfUnclaimed() }
}

nonisolated final class HLSStartupPrefetchedLegTransport: HLSRemoteRangeTransport {
    private let initialStreamLock: OSAllocatedUnfairLock<(any HLSRemoteRangeTransportStream)?>
    private let fallbackTransport: any HLSRemoteRangeTransport

    init(
        initialStream: any HLSRemoteRangeTransportStream,
        fallbackTransport: any HLSRemoteRangeTransport = HLSRemoteRangeSystemTransport.shared
    ) {
        self.initialStreamLock = OSAllocatedUnfairLock(initialState: initialStream)
        self.fallbackTransport = fallbackTransport
    }

    func start(request: URLRequest) -> any HLSRemoteRangeTransportStream {
        if let initialStream = initialStreamLock.withLock({ current -> (any HLSRemoteRangeTransportStream)? in
            let taken = current
            current = nil
            return taken
        }) {
            return initialStream
        }
        return fallbackTransport.start(request: request)
    }
}

nonisolated struct HLSRemoteRangeSystemTransport: HLSRemoteRangeTransport {
    static let shared = HLSRemoteRangeSystemTransport()
    func start(request: URLRequest) -> any HLSRemoteRangeTransportStream {
        let started = HLSRemoteRangeStreamingSession.shared.start(request: request)
        return HLSRemoteRangeSessionTransportStream(task: started.task, handler: started.handler)
    }
}


nonisolated final class HLSRemoteRangePreparedCandidate: @unchecked Sendable {
    let sourceURL: URL
    let sourceIndex: Int
    let task: URLSessionDataTask
    let handler: HLSRemoteRangeStreamHandler
    let cacheCollector: VideoRangeStreamCacheCollector?
    let range: HTTPByteRange
    private(set) var startupChunkSize: Int
    private(set) var transform: HLSMediaSegmentTransform?
    private(set) var firstChunkElapsedMilliseconds: Double = 0
    private(set) var firstOutboundChunk = Data()
    private(set) var receivedByteCount = 0
    private(set) var firstByteCount = 0
    private(set) var firstByteElapsedMilliseconds: Double = 0
    private(set) var firstByteAt: CFTimeInterval = 0
    var finishedByteCount = 0
    private var iterator: AsyncThrowingStream<Data, Error>.Iterator
    var didApplyTransform = false
    var finishedPayload: VideoRangeStreamCachePayload?
    var keptConnectionAlive = false
    var finalSourceURL: URL?
    var resumedCount = 0
    var stalledURLs: [URL] = []
    var finalLegBytes: Int64 = 0
    init(sourceURL: URL, sourceIndex: Int, task: URLSessionDataTask, handler: HLSRemoteRangeStreamHandler,
        cacheCollector: VideoRangeStreamCacheCollector?, range: HTTPByteRange, startupChunkSize: Int = 32 * 1024,
        transform: HLSMediaSegmentTransform? = nil) {
        self.sourceURL = sourceURL
        self.sourceIndex = sourceIndex
        self.task = task
        self.handler = handler
        self.cacheCollector = cacheCollector
        self.range = range
        self.startupChunkSize = min(max(startupChunkSize, 24 * 1024), 96 * 1024)
        self.transform = transform
        self.iterator = handler.chunks.makeAsyncIterator()
    }
    func prepareFirstChunk(startupChunkSize: Int, transform: HLSMediaSegmentTransform?, startedAt: CFTimeInterval)
        async throws {
        self.startupChunkSize = min(max(startupChunkSize, 24 * 1024), 96 * 1024)
        self.transform = transform
        var chunk = Data()
        chunk.reserveCapacity(self.startupChunkSize)
        var didNotifyFirstByte = false
        while let data = try await iterator.next() {
            try Task.checkCancellation()
            if !data.isEmpty {
                receivedByteCount += data.count
                if !didNotifyFirstByte {
                    didNotifyFirstByte = true
                    firstByteCount = data.count
                    firstByteAt = CACurrentMediaTime()
                    firstByteElapsedMilliseconds = max((firstByteAt - startedAt) * 1_000, 0)
                }
            }
            try cacheCollector?.append(data)
            chunk.append(data)
            guard chunk.count >= self.startupChunkSize, let outbound = HLSRemoteRangeStreamer.resolveOutboundChunk(
                    chunk, transform: transform, didApplyTransform: &didApplyTransform, allowIncomplete: false)
            else { continue }
            firstOutboundChunk = outbound
            firstChunkElapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: startedAt)
            return }
        guard !chunk.isEmpty, let outbound = HLSRemoteRangeStreamer.resolveOutboundChunk(
                chunk, transform: transform, didApplyTransform: &didApplyTransform, allowIncomplete: true)
        else { throw HLSBridgeRemoteFailure.emptyResponse(url: sourceURL, range: range) }
        firstOutboundChunk = outbound
        firstChunkElapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: startedAt)
    }
    func nextChunk() async throws -> Data? {
        let data = try await iterator.next()
        receivedByteCount += data?.count ?? 0
        return data
    }
    deinit {
        HLSRemoteRangeStreamingSession.shared.cancel(task: task, handler: handler)
        cacheCollector?.cancel()
    }
}

nonisolated final class HLSRemoteRangeTransportPreparedCandidate: @unchecked Sendable {
    let sourceURL: URL
    let sourceIndex: Int
    let startedAt: CFTimeInterval
    let stream: any HLSRemoteRangeTransportStream
    let cacheCollector: VideoRangeStreamCacheCollector?
    let range: HTTPByteRange
    let startupChunkSize: Int
    let transform: HLSMediaSegmentTransform?
    private(set) var firstOutboundChunk = Data()
    private(set) var firstByteCount = 0
    private(set) var firstByteElapsedMilliseconds: Double = 0
    private(set) var firstByteAt: CFTimeInterval = 0
    private var iterator: AsyncThrowingStream<Data, Error>.Iterator
    var didApplyTransform = false

    init(
        sourceURL: URL, sourceIndex: Int, startedAt: CFTimeInterval, stream: any HLSRemoteRangeTransportStream,
        cacheCollector: VideoRangeStreamCacheCollector?, range: HTTPByteRange, startupChunkSize: Int,
        transform: HLSMediaSegmentTransform?
    ) {
        self.sourceURL = sourceURL
        self.sourceIndex = sourceIndex
        self.startedAt = startedAt
        self.stream = stream
        self.cacheCollector = cacheCollector
        self.range = range
        self.startupChunkSize = min(max(startupChunkSize, 24 * 1024), 96 * 1024)
        self.transform = transform
        self.iterator = stream.chunks.makeAsyncIterator()
    }

    func prepareFirstChunk() async throws {
        var chunk = Data()
        chunk.reserveCapacity(startupChunkSize)
        var didNotifyFirstByte = false
        while let rawData = try await iterator.next() {
            try Task.checkCancellation()
            guard !rawData.isEmpty else { continue }
            let remaining = Int(range.length) - chunk.count
            if remaining <= 0 { break }
            let data = rawData.count > remaining ? Data(rawData.prefix(remaining)) : rawData
            if !didNotifyFirstByte {
                didNotifyFirstByte = true
                firstByteCount = data.count
                firstByteAt = CACurrentMediaTime()
                firstByteElapsedMilliseconds = max((firstByteAt - startedAt) * 1_000, 0)
            }
            try cacheCollector?.append(data)
            chunk.append(data)
            guard chunk.count >= startupChunkSize,
                let outbound = HLSRemoteRangeStreamer.resolveOutboundChunk(
                    chunk, transform: transform, didApplyTransform: &didApplyTransform, allowIncomplete: false)
            else { continue }
            firstOutboundChunk = outbound
            return
        }
        guard !chunk.isEmpty,
            let outbound = HLSRemoteRangeStreamer.resolveOutboundChunk(
                chunk, transform: transform, didApplyTransform: &didApplyTransform, allowIncomplete: true)
        else { throw HLSBridgeRemoteFailure.emptyResponse(url: sourceURL, range: range) }
        firstOutboundChunk = outbound
    }

    func nextChunk() async throws -> Data? {
        try await iterator.next()
    }

    deinit {
        stream.cancel()
        cacheCollector?.cancel()
    }
}

nonisolated enum PlaybackRangeStreamingSessionCoordinator {
    static func refreshForNetworkPathChange() {
        HLSRemoteRangeStreamingSession.shared.refreshForNetworkPathChange()
        HLSTransferPaceMeter.shared.reset()
        HLSRequestPriorityScheduler.shared.updateConfiguration(.forEnvironment(.current))
    }
}

nonisolated final class HLSRemoteRangeStreamingSession: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct State: @unchecked Sendable {
        var session: URLSession?
        var handlers: [ObjectIdentifier: HLSRemoteRangeStreamHandler] = [:]
    }
    static let shared = HLSRemoteRangeStreamingSession()
    private let delegateQueue: OperationQueue
    private let state = OSAllocatedUnfairLock(initialState: State())
    private override init() {
        delegateQueue = OperationQueue()
        // URLSessionDataDelegate requires a serial delegateQueue so didReceive(data:)
        // chunks and didCompleteWithError are strictly ordered per task.
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.qualityOfService = .userInitiated
        super.init()
        let initialSession = URLSession(
            configuration: BiliURLSessionFactory.makePlaybackStreamingConfiguration(), delegate: self,
            delegateQueue: delegateQueue)
        state.withLock { $0.session = initialSession }
    }
    func start(request: URLRequest) -> (task: URLSessionDataTask, handler: HLSRemoteRangeStreamHandler) {
        let handler = HLSRemoteRangeStreamHandler()
        let task = state.withLock { s -> URLSessionDataTask in
            let activeSession: URLSession
            if let existing = s.session {
                activeSession = existing
            } else {
                let created = URLSession(
                    configuration: BiliURLSessionFactory.makePlaybackStreamingConfiguration(), delegate: self,
                    delegateQueue: delegateQueue)
                s.session = created
                activeSession = created
            }
            let task = activeSession.dataTask(with: request)
            s.handlers[ObjectIdentifier(task)] = handler
            return task
        }
        task.resume()
        return (task, handler)
    }
    /// Atomically detaches the handler, cancels the URLSessionTask, and immediately finishes
    /// both `response()` and `chunks` with `CancellationError` so awaiting coroutines never
    /// deadlock when `didCompleteWithError` arrives after detachment.
    func cancel(task: URLSessionTask, handler fallbackHandler: HLSRemoteRangeStreamHandler? = nil) {
        let removedHandler = state.withLock { $0.handlers.removeValue(forKey: ObjectIdentifier(task)) }
        task.cancel()
        (removedHandler ?? fallbackHandler)?.complete(error: CancellationError())
    }
    func finish(task: URLSessionTask) {
        state.withLock { $0.handlers[ObjectIdentifier(task)] = nil }
    }
    func refreshForNetworkPathChange() {
        let newSession = URLSession(
            configuration: BiliURLSessionFactory.makePlaybackStreamingConfiguration(), delegate: self,
            delegateQueue: delegateQueue)
        let oldSession = state.withLock { s -> URLSession? in
            let previous = s.session
            s.session = newSession
            return previous
        }
        oldSession?.finishTasksAndInvalidate()
    }
    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let handler = handler(for: dataTask) else {
            completionHandler(.cancel)
            return }
        handler.receive(response: response)
        completionHandler(.allow)
    }
    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        handler(for: dataTask)?.receive(data: data)
    }
    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        popHandler(for: task)?.complete(error: error)
    }
    private func handler(for task: URLSessionTask) -> HLSRemoteRangeStreamHandler? {
        state.withLock { $0.handlers[ObjectIdentifier(task)] }
    }
    private func popHandler(for task: URLSessionTask) -> HLSRemoteRangeStreamHandler? {
        state.withLock { $0.handlers.removeValue(forKey: ObjectIdentifier(task)) }
    }
}

nonisolated final class HLSRemoteRangeStreamHandler: Sendable {
    private struct State: Sendable {
        var responseContinuation: CheckedContinuation<URLResponse, Error>?
        var responseResult: Result<URLResponse, Error>?
        var didFinishChunks = false
    }
    let chunks: AsyncThrowingStream<Data, Error>
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let chunkContinuation: AsyncThrowingStream<Data, Error>.Continuation
    init() {
        var continuation: AsyncThrowingStream<Data, Error>.Continuation?
        self.chunks = AsyncThrowingStream(Data.self, bufferingPolicy: .unbounded) { continuation = $0 }
        self.chunkContinuation = continuation!
    }
    func response() async throws -> URLResponse {
        try await withCheckedThrowingContinuation { continuation in
            let resolved = state.withLock { s -> Result<URLResponse, Error>? in
                if let responseResult = s.responseResult { return responseResult }
                s.responseContinuation = continuation
                return nil
            }
            if let resolved {
                continuation.resume(with: resolved)
            }
        }
    }
    func receive(response: URLResponse) { completeResponse(.success(response)) }
    func receive(data: Data) { chunkContinuation.yield(data) }
    func complete(error: Error?) {
        let (pendingResponse, shouldFinishChunks) = state.withLock {
            s -> ((CheckedContinuation<URLResponse, Error>, Result<URLResponse, Error>)?, Bool) in
            var pending: (CheckedContinuation<URLResponse, Error>, Result<URLResponse, Error>)?
            if s.responseResult == nil {
                let result: Result<URLResponse, Error> =
                    error.map { .failure($0) } ?? .failure(PlayerEngineError.unsupportedMedia)
                s.responseResult = result
                if let continuation = s.responseContinuation {
                    s.responseContinuation = nil
                    pending = (continuation, result)
                }
            }
            let finishChunks: Bool
            if !s.didFinishChunks {
                s.didFinishChunks = true
                finishChunks = true
            } else {
                finishChunks = false
            }
            return (pending, finishChunks)
        }
        if let pendingResponse {
            pendingResponse.0.resume(with: pendingResponse.1)
        }
        if shouldFinishChunks {
            if let error {
                chunkContinuation.finish(throwing: error)
            } else {
                chunkContinuation.finish()
            }
        }
    }
    private func completeResponse(_ result: Result<URLResponse, Error>) {
        let continuation = state.withLock { s -> CheckedContinuation<URLResponse, Error>? in
            guard s.responseResult == nil else { return nil }
            s.responseResult = result
            let pending = s.responseContinuation
            s.responseContinuation = nil
            return pending
        }
        continuation?.resume(with: result)
    }
}

enum VideoRangeStreamCachePayload: Sendable {
    case data(Data)
    case file(URL)
    nonisolated var byteCount: Int {
        switch self {
        case .data(let data): data.count
        case .file(let url): (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
    }
    nonisolated func loadData() throws -> Data {
        switch self {
        case .data(let data): data
        case .file(let url): try Data(contentsOf: url, options: .mappedIfSafe)
        }
    }
    nonisolated func cleanup() {
        if case .file(let url) = self { try? FileManager.default.removeItem(at: url) }
    }
}

nonisolated final class VideoRangeStreamCacheCollector: Sendable {
    private struct State: @unchecked Sendable {
        var data: Data?
        var handle: FileHandle?
        var isFinished = false
    }
    private let fileURL: URL?
    private let state: OSAllocatedUnfairLock<State>
    init?(range: HTTPByteRange, cacheLimit: Int64) {
        guard range.length <= cacheLimit else { return nil }
        if range.length > 1_500_000 {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
                "cc.bili.hls-stream-cache", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let candidateURL = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("tmp")
            FileManager.default.createFile(atPath: candidateURL.path, contents: nil)
            if let handle = try? FileHandle(forWritingTo: candidateURL) {
                self.fileURL = candidateURL
                self.state = OSAllocatedUnfairLock(initialState: State(data: nil, handle: handle))
            } else {
                self.fileURL = nil
                self.state = OSAllocatedUnfairLock(initialState: State(data: Data(), handle: nil))
            }
        } else {
            self.fileURL = nil
            var buffer = Data()
            buffer.reserveCapacity(Int(range.length))
            self.state = OSAllocatedUnfairLock(initialState: State(data: buffer, handle: nil))
        }
    }
    func append(_ chunk: Data) throws {
        try state.withLock { s in
            guard !s.isFinished else { return }
            if let handle = s.handle {
                try handle.write(contentsOf: chunk)
            } else {
                s.data?.append(chunk)
            }
        }
    }
    func finish() throws -> VideoRangeStreamCachePayload? {
        let outcome = state.withLock { s -> (handle: FileHandle?, data: Data?)? in
            guard !s.isFinished else { return nil }
            s.isFinished = true
            let handle = s.handle
            s.handle = nil
            let data = s.data
            s.data = nil
            return (handle, data)
        }
        guard let outcome else { return nil }
        if let handle = outcome.handle {
            try handle.close()
        }
        return fileURL.map { .file($0) } ?? outcome.data.map { .data($0) }
    }
    func cancel() {
        let cleanup = state.withLock { s -> (shouldCleanup: Bool, handle: FileHandle?) in
            guard !s.isFinished else { return (false, nil) }
            s.isFinished = true
            let handle = s.handle
            s.handle = nil
            s.data = nil
            return (true, handle)
        }
        guard cleanup.shouldCleanup else { return }
        try? cleanup.handle?.close()
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }
    deinit { cancel() }
}
