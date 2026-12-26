import Foundation
import os

nonisolated struct BiliWebPagePlayInfoStreamResult: Sendable {
    let json: String?
    let fullPageData: Data?
    let receivedByteCount: Int
    let expectedByteCount: Int64?
    let elapsedMilliseconds: Int
}

/// The opening brace has already been consumed. JSON structural bytes cannot
/// occur inside a multibyte UTF-8 code point.
nonisolated struct JSONObjectBoundaryScanner: Sendable {
    private var depth = 1
    private var isInsideString = false
    private var isEscaped = false

    mutating func closesObject(_ byte: UInt8) -> Bool {
        if isInsideString {
            if isEscaped { isEscaped = false }
            else if byte == UInt8(ascii: "\\") { isEscaped = true }
            else if byte == UInt8(ascii: "\"") { isInsideString = false }
        } else if byte == UInt8(ascii: "\"") {
            isInsideString = true
        } else if byte == UInt8(ascii: "{") {
            depth += 1
        } else if byte == UInt8(ascii: "}") {
            depth -= 1
            return depth == 0
        }
        return false
    }
}

nonisolated struct BiliWebPagePlayInfoStreamParser: Sendable {
    static let markerStrings = ["window.__playinfo__=", "window.__playinfo__ =", "__playinfo__="]
    private static let markers = markerStrings.map { Data($0.utf8) }
    private static let maximumMarkerLength = markers.map(\.count).max() ?? 0
    private(set) var buffer = Data()
    private var markerSearchStart = 0
    private var scanIndex, objectStartIndex: Int?
    private var scanner = JSONObjectBoundaryScanner()
    private(set) var extractedJSON: String?
    mutating func append(_ chunk: Data) -> String? {
        if !chunk.isEmpty { buffer.append(chunk) }
        if let extractedJSON { return extractedJSON }
        if scanIndex == nil { locateMarker() }
        guard var index = scanIndex else { return nil }
        if objectStartIndex == nil {
            while index < buffer.count {
                if buffer[index] == UInt8(ascii: "{") {
                    objectStartIndex = index
                    index += 1
                    break
                }
                index += 1
            }
            scanIndex = index
            guard objectStartIndex != nil else { return nil }
        }
        while index < buffer.count {
            if scanner.closesObject(buffer[index]), let objectStartIndex {
                guard let json = String(data: buffer[objectStartIndex...index], encoding: .utf8) else { return nil }
                extractedJSON = json
                scanIndex = index + 1
                return json
            }
            index += 1
        }
        scanIndex = index
        return nil
    }
    private mutating func locateMarker() {
        for marker in Self.markers where buffer.count - markerSearchStart >= marker.count {
            if let range = buffer.range(of: marker, in: markerSearchStart..<buffer.endIndex) {
                scanIndex = range.upperBound
                return
            }
        }
        markerSearchStart = max(0, buffer.count - Self.maximumMarkerLength + 1)
    }
}

nonisolated final class BiliWebPagePlayInfoStreamingSession: Sendable {
    static let shared = BiliWebPagePlayInfoStreamingSession()
    private let delegate: BiliWebPagePlayInfoStreamingDelegate
    private let session: URLSession
    private init() {
        let delegate = BiliWebPagePlayInfoStreamingDelegate()
        self.delegate = delegate
        session = URLSession(configuration: BiliURLSessionFactory.makeWebPageStreamingConfiguration(),
            delegate: delegate, delegateQueue: delegate.delegateQueue)
    }
    func fetch(request: URLRequest, priority: Float = URLSessionTask.highPriority) async throws
        -> BiliWebPagePlayInfoStreamResult
    { try await delegate.fetch(session: session, request: request, priority: priority) }
}

private nonisolated final class BiliWebPagePlayInfoStreamingDelegate: NSObject, URLSessionDataDelegate,
    @unchecked Sendable {
    let delegateQueue: OperationQueue
    private let handlers = OSAllocatedUnfairLock<[Int: BiliWebPagePlayInfoStreamHandler]>(initialState: [:])
    override init() {
        delegateQueue = OperationQueue()
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.qualityOfService = .userInitiated
        super.init()
    }
    func fetch(session: URLSession, request: URLRequest, priority: Float) async throws
        -> BiliWebPagePlayInfoStreamResult {
        let taskBox = CancellableSessionTaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let handler = BiliWebPagePlayInfoStreamHandler(continuation: continuation)
                let task = session.dataTask(with: request)
                task.priority = priority
                handlers.withLock { $0[task.taskIdentifier] = handler }
                taskBox.bind(task)
                task.resume()
            }
        } onCancel: { taskBox.cancel() }
    }
    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let handler = handlers.withLock({ $0[dataTask.taskIdentifier] }) else {
            completionHandler(.cancel)
            return
        }
        handler.receive(response: response)
        completionHandler(.allow)
    }
    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let handler = handlers.withLock({ $0[dataTask.taskIdentifier] }) else { return }
        if handler.receive(data: data) {
            _ = handlers.withLock { $0.removeValue(forKey: dataTask.taskIdentifier) }
            dataTask.cancel()
        }
    }
    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        handlers.withLock { $0.removeValue(forKey: task.taskIdentifier) }?.complete(error: error)
    }
}

private nonisolated final class BiliWebPagePlayInfoStreamHandler: Sendable {
    private struct State: Sendable {
        var continuation: CheckedContinuation<BiliWebPagePlayInfoStreamResult, Error>?
        var parser = BiliWebPagePlayInfoStreamParser()
        var response: URLResponse?
    }
    private let startedAt = Date()
    private let state: OSAllocatedUnfairLock<State>
    init(continuation: CheckedContinuation<BiliWebPagePlayInfoStreamResult, Error>) {
        self.state = OSAllocatedUnfairLock(initialState: State(continuation: continuation))
    }
    func receive(response: URLResponse) { state.withLock { $0.response = response } }
    func receive(data: Data) -> Bool {
        let resolved: (CheckedContinuation<BiliWebPagePlayInfoStreamResult, Error>, BiliWebPagePlayInfoStreamResult)? =
            state.withLock { s in
                guard let continuation = s.continuation, let json = s.parser.append(data) else { return nil }
                s.continuation = nil
                return (continuation, makeResult(json: json, fullPageData: nil, state: s))
            }
        guard let (continuation, result) = resolved else { return false }
        continuation.resume(returning: result)
        return true
    }
    func complete(error: Error?) {
        let outcome: (CheckedContinuation<BiliWebPagePlayInfoStreamResult, Error>,
            Result<BiliWebPagePlayInfoStreamResult, Error>)? =
            state.withLock { s in
                guard let continuation = s.continuation else { return nil }
                s.continuation = nil
                if let error { return (continuation, .failure(error)) }
                guard s.response != nil else { return (continuation, .failure(URLError(.badServerResponse))) }
                let json = s.parser.append(Data())
                return (continuation, .success(makeResult(json: json, fullPageData: s.parser.buffer, state: s)))
            }
        if let (continuation, result) = outcome {
            continuation.resume(with: result)
        }
    }
    private func makeResult(json: String?, fullPageData: Data?, state s: State) -> BiliWebPagePlayInfoStreamResult {
        let expected = s.response?.expectedContentLength ?? NSURLSessionTransferSizeUnknown
        return BiliWebPagePlayInfoStreamResult(json: json, fullPageData: fullPageData,
            receivedByteCount: s.parser.buffer.count, expectedByteCount: expected > 0 ? expected : nil,
            elapsedMilliseconds: max(0, Int((Date().timeIntervalSince(startedAt) * 1_000).rounded())))
    }
}

private nonisolated final class CancellableSessionTaskBox: Sendable {
    private struct State: Sendable {
        var storedTask: URLSessionTask?
        var isCancelled = false
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    func bind(_ task: URLSessionTask) {
        let shouldCancel = state.withLock { s in
            s.storedTask = task
            return s.isCancelled
        }
        if shouldCancel { task.cancel() }
    }
    func cancel() {
        let task = state.withLock { s -> URLSessionTask? in
            s.isCancelled = true
            return s.storedTask
        }
        task?.cancel()
    }
}

nonisolated struct URLCacheStatistics: Sendable {
    let memoryUsage, memoryCapacity, diskUsage, diskCapacity: Int
}

nonisolated struct BiliNetworkRetryPolicy: Sendable {
    let label: String
    let attempts: Int
    let baseDelayNanoseconds, maxDelayNanoseconds, jitterNanoseconds: UInt64
    let retryStatusCodes: Set<Int>
    let retryMethods: Set<String>
    let retriesEmptyData: Bool
    init(label: String = "custom", attempts: Int, baseDelayNanoseconds: UInt64, maxDelayNanoseconds: UInt64,
        jitterNanoseconds: UInt64, retryStatusCodes: Set<Int> = Self.defaultRetryStatusCodes,
        retryMethods: Set<String> = Self.defaultRetryMethods, retriesEmptyData: Bool = false) {
        self.label = label
        self.attempts = max(1, attempts)
        self.baseDelayNanoseconds = baseDelayNanoseconds
        self.maxDelayNanoseconds = max(baseDelayNanoseconds, maxDelayNanoseconds)
        self.jitterNanoseconds = jitterNanoseconds
        self.retryStatusCodes = retryStatusCodes
        self.retryMethods = retryMethods
        self.retriesEmptyData = retriesEmptyData
    }
    static let api = BiliNetworkRetryPolicy(label: "api", attempts: 2, baseDelayNanoseconds: 120_000_000,
        maxDelayNanoseconds: 260_000_000, jitterNanoseconds: 60_000_000, retriesEmptyData: true)
    static let idempotentMutation = BiliNetworkRetryPolicy(
        label: "idempotentMutation", attempts: 2, baseDelayNanoseconds: 160_000_000, maxDelayNanoseconds: 320_000_000,
        jitterNanoseconds: 60_000_000, retryMethods: ["POST"], retriesEmptyData: true)
    static let image = BiliNetworkRetryPolicy(label: "image", attempts: 2, baseDelayNanoseconds: 70_000_000,
        maxDelayNanoseconds: 180_000_000, jitterNanoseconds: 50_000_000)
    static let imageFailover = BiliNetworkRetryPolicy(
        label: "imageFailover", attempts: 1, baseDelayNanoseconds: 0, maxDelayNanoseconds: 0, jitterNanoseconds: 0)
    static let playbackProbe = BiliNetworkRetryPolicy(
        label: "playbackProbe", attempts: 2, baseDelayNanoseconds: 45_000_000, maxDelayNanoseconds: 120_000_000,
        jitterNanoseconds: 35_000_000)
    static let playbackShortResource = BiliNetworkRetryPolicy(
        label: "playbackShortResource", attempts: 2, baseDelayNanoseconds: 90_000_000, maxDelayNanoseconds: 220_000_000,
        jitterNanoseconds: 60_000_000, retriesEmptyData: true)
    private static let defaultRetryMethods: Set<String> = ["GET", "HEAD", "OPTIONS"]
    private static let defaultRetryStatusCodes: Set<Int> = [408, 425, 429, 500, 502, 503, 504, 522, 523, 524]
    func delayNanoseconds(afterFailureAt attemptIndex: Int) -> UInt64 {
        let scaled = min(maxDelayNanoseconds, baseDelayNanoseconds * UInt64(max(attemptIndex + 1, 1)))
        let jitter = jitterNanoseconds > 0 ? UInt64.random(in: 0...jitterNanoseconds) : 0
        return min(maxDelayNanoseconds, scaled + jitter)
    }
    func canRetry(_ request: URLRequest) -> Bool { retryMethods.contains((request.httpMethod ?? "GET").uppercased()) }
    func shouldRetry(statusCode: Int) -> Bool { retryStatusCodes.contains(statusCode) }
}

nonisolated enum RetryAfterHTTPDateParser {
    private static let formatterLock: OSAllocatedUnfairLock<DateFormatter> = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss 'GMT'"
        return OSAllocatedUnfairLock(initialState: formatter)
    }()
    static func parse(_ header: String) -> Date? { formatterLock.withLock { $0.date(from: header) } }
}

nonisolated enum BiliNetworkRetry {
    static func data(session: URLSession, request: URLRequest, priority: Float = URLSessionTask.defaultPriority,
        priorityHandle: BiliNetworkTaskPriorityHandle? = nil, policy: BiliNetworkRetryPolicy
    ) async throws -> (Data, URLResponse) {
        try await data(request: request, policy: policy) {
            try await dataOnce(session: session, request: request, priority: priority, priorityHandle: priorityHandle)
        }
    }
    static func data(sessionProvider: @escaping @Sendable () -> BiliPlaybackNetworkSessionLease, request: URLRequest,
        priority: Float = URLSessionTask.defaultPriority, priorityHandle: BiliNetworkTaskPriorityHandle? = nil,
        policy: BiliNetworkRetryPolicy) async throws -> (Data, URLResponse) {
        try await data(request: request, policy: policy) {
            let lease = sessionProvider()
            defer { withExtendedLifetime(lease) {} }
            return try await dataOnce(
                session: lease.session, request: request, priority: priority, priorityHandle: priorityHandle)
        }
    }
    private static func data(request: URLRequest, policy: BiliNetworkRetryPolicy,
        operation: @escaping @Sendable () async throws -> (Data, URLResponse)) async throws -> (Data, URLResponse) {
        let canRetryRequest = policy.canRetry(request)
        var lastError: Error?
        let startedAt = Date()
        for attempt in 0..<policy.attempts {
            try Task.checkCancellation()
            do {
                let (data, response) = try await operation()
                if canRetryRequest, attempt < policy.attempts - 1,
                    let reason = retryReason(data: data, response: response, policy: policy) {
                    guard let delay = retryDelayNanoseconds(response: response, policy: policy, attempt: attempt) else {
                        return (data, response)
                    }
                    logRetry(policy: policy, request: request, attempt: attempt, reason: reason, startedAt: startedAt,
                        delayNanoseconds: delay)
                    if delay > 0 { try await Task.sleep(nanoseconds: delay) }
                    continue
                }
                return (data, response)
            } catch {
                guard canRetryRequest, attempt < policy.attempts - 1, let reason = retryReason(error: error) else {
                    if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                        PlayerMetricsLog.logger.error(
                            "networkRetryFinalFailure policy=\(policy.label, privacy: .public) attempt=\(attempt + 1, privacy: .public)/\(policy.attempts, privacy: .public) method=\(request.httpMethod ?? "GET", privacy: .public) host=\(request.url?.host ?? "-", privacy: .public) path=\(diagnosticPath(for: request.url), privacy: .public) elapsedMs=\(elapsedMilliseconds(since: startedAt), privacy: .public) error=\(String(describing: error), privacy: .public)"
                        )
                    }
                    throw error
                }
                lastError = error
                let delay = policy.delayNanoseconds(afterFailureAt: attempt)
                logRetry(policy: policy, request: request, attempt: attempt, reason: reason, startedAt: startedAt,
                    delayNanoseconds: delay)
                if delay > 0 { try await Task.sleep(nanoseconds: delay) }
            }
        }
        throw lastError ?? URLError(.unknown)
    }
    static func retryDelayNanoseconds(response: URLResponse, policy: BiliNetworkRetryPolicy, attempt: Int,
        now: Date = Date()) -> UInt64? {
        let fallback = policy.delayNanoseconds(afterFailureAt: attempt)
        guard let http = response as? HTTPURLResponse, http.statusCode == 429 || http.statusCode == 503,
            let header = http.value(forHTTPHeaderField: "Retry-After")?.trimmedNil
        else { return fallback }
        let seconds: TimeInterval
        if let integer = UInt64(header) {
            guard integer <= 2 else { return nil }
            seconds = TimeInterval(integer)
        } else {
            guard let date = RetryAfterHTTPDateParser.parse(header) else { return fallback }
            seconds = max(0, date.timeIntervalSince(now))
            guard seconds <= 2 else { return nil }
        }
        return max(fallback, UInt64((seconds * 1_000_000_000).rounded(.up)))
    }
    private static func dataOnce(session: URLSession, request: URLRequest, priority: Float,
        priorityHandle: BiliNetworkTaskPriorityHandle?) async throws -> (Data, URLResponse) {
        let taskBox = CancellableSessionTaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.dataTask(with: request) { data, response, error in
                    priorityHandle?.unbind()
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let data, let response {
                        continuation.resume(returning: (data, response))
                    } else { continuation.resume(throwing: URLError(.badServerResponse)) }
                }
                priorityHandle?.bind(task: task, fallbackPriority: priority)
                if priorityHandle == nil { task.priority = priority }
                taskBox.bind(task)
                task.resume()
            }
        } onCancel: { taskBox.cancel() }
    }
    private static func retryReason(data: Data, response: URLResponse, policy: BiliNetworkRetryPolicy) -> String? {
        if policy.retriesEmptyData, data.isEmpty { return "emptyData" }
        guard let http = response as? HTTPURLResponse, policy.shouldRetry(statusCode: http.statusCode) else {
            return nil
        }
        return "status=\(http.statusCode)"
    }
    private static func retryReason(error: Error) -> String? {
        guard !(error is CancellationError), let urlError = error as? URLError else { return nil }
        switch urlError.code {
        case .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .networkConnectionLost,
            .notConnectedToInternet, .cannotLoadFromNetwork, .badServerResponse, .resourceUnavailable:
            return "urlError=\(urlError.code.rawValue)"
        default: return nil
        }
    }
    private static func logRetry(policy: BiliNetworkRetryPolicy, request: URLRequest, attempt: Int, reason: String,
        startedAt: Date, delayNanoseconds: UInt64) {
        let delayMs = Int((Double(delayNanoseconds) / 1_000_000).rounded())
        PlayerMetricsLog.logger.info(
            "networkRetry policy=\(policy.label, privacy: .public) attempt=\(attempt + 1, privacy: .public)/\(policy.attempts, privacy: .public) reason=\(reason, privacy: .public) method=\(request.httpMethod ?? "GET", privacy: .public) host=\(request.url?.host ?? "-", privacy: .public) path=\(diagnosticPath(for: request.url), privacy: .public) elapsedMs=\(elapsedMilliseconds(since: startedAt), privacy: .public) delayMs=\(delayMs, privacy: .public)"
        )
    }
    private static func elapsedMilliseconds(since start: Date) -> Int {
        max(0, Int((Date().timeIntervalSince(start) * 1000).rounded()))
    }
    private static func diagnosticPath(for url: URL?) -> String {
        guard let url else { return "-" }
        if url.host?.contains("bilibili.com") == true {
            switch url.path {
            case "/x/player/playurl", "/x/player/wbi/playurl": return "playurl"
            case "/x/web-interface/view": return "detail"
            case "/x/web-interface/archive/related": return "related"
            default: break
            }
        }
        return url.path.isEmpty ? "/" : url.path
    }
}

nonisolated final class BiliNetworkTaskPriorityHandle: Sendable {
    private struct State: Sendable {
        var task: URLSessionTask?
        var requestedPriority: Float
    }
    private let state: OSAllocatedUnfairLock<State>
    init(priority: Float) {
        state = OSAllocatedUnfairLock(initialState: State(requestedPriority: Self.normalized(priority)))
    }
    var currentPriority: Float { state.withLock { $0.requestedPriority } }
    func promote(to priority: Float) { updatePriority(priority, onlyIfHigher: true) }
    func setPriority(_ priority: Float) { updatePriority(priority, onlyIfHigher: false) }
    private func updatePriority(_ priority: Float, onlyIfHigher: Bool) {
        let normalized = Self.normalized(priority)
        let boundTask: URLSessionTask? = state.withLock { s in
            guard onlyIfHigher ? normalized > s.requestedPriority : normalized != s.requestedPriority else {
                return nil
            }
            s.requestedPriority = normalized
            return s.task
        }
        boundTask?.priority = normalized
    }
    func bind(task: URLSessionTask, fallbackPriority: Float) {
        let priority = state.withLock { s -> Float in
            s.requestedPriority = max(s.requestedPriority, Self.normalized(fallbackPriority))
            s.task = task
            return s.requestedPriority
        }
        task.priority = priority
    }
    func unbind() { state.withLock { $0.task = nil } }
    private static func normalized(_ priority: Float) -> Float {
        min(max(priority, URLSessionTask.lowPriority), URLSessionTask.highPriority)
    }
}

actor BiliReadRequestCoalescer {
    static let shared = BiliReadRequestCoalescer()
    private struct Waiter {
        let priority: Float
        let continuation: CheckedContinuation<Data, Error>
    }
    private struct Entry {
        let id: UUID
        let task: Task<Void, Never>
        let priorityHandle: BiliNetworkTaskPriorityHandle
        var waiters: [UUID: Waiter]
    }
    private var entries: [String: Entry] = [:]
    func data(for key: String, operation: @escaping @Sendable () async throws -> Data) async throws -> Data {
        try await data(for: key, priority: URLSessionTask.defaultPriority) { _ in try await operation() }
    }
    func data(for key: String, priority: Float = URLSessionTask.defaultPriority,
        operation: @escaping @Sendable (BiliNetworkTaskPriorityHandle) async throws -> Data) async throws -> Data {
        try Task.checkCancellation()
        let startedAt = Date()
        let waiterID = UUID()
        let isShared = entries[key] != nil
        do {
            let data: Data = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    if let handle = entries[key]?.priorityHandle {
                        entries[key]?.waiters[waiterID] = Waiter(priority: priority, continuation: continuation)
                        // promote only raises the current priority. Joining never requires a full scan.
                        handle.promote(to: priority)
                    } else {
                        let priorityHandle = BiliNetworkTaskPriorityHandle(priority: priority)
                        let entryID = UUID()
                        let createdTask = Task { [weak self, priorityHandle] in
                            let result: Result<Data, Error>
                            do { result = .success(try await operation(priorityHandle)) } catch {
                                result = .failure(error)
                            }
                            await self?.completeEntry(for: key, entryID: entryID, result: result)
                        }
                        entries[key] = Entry(id: entryID, task: createdTask, priorityHandle: priorityHandle,
                            waiters: [waiterID: Waiter(priority: priority, continuation: continuation)])
                    }
                }
            } onCancel: {
                Task { await self.cancelWaiter(waiterID, for: key) }
            }
            ResourceLoadingDiagnostics.shared.record(isShared ? .readRequestShared : .readRequestOwner,
                durationMilliseconds: elapsedMilliseconds(since: startedAt))
            return data
        } catch {
            ResourceLoadingDiagnostics.shared.record(
                .readRequestFailure, durationMilliseconds: elapsedMilliseconds(since: startedAt),
                details: ["role": isShared ? "shared" : "owner"])
            throw error
        }
    }
    private func completeEntry(for key: String, entryID: UUID, result: Result<Data, Error>) {
        guard let entry = entries[key], entry.id == entryID else { return }
        entries[key] = nil
        for waiter in entry.waiters.values { waiter.continuation.resume(with: result) }
    }
    private func cancelWaiter(_ waiterID: UUID, for key: String) {
        guard let waiter = entries[key]?.waiters.removeValue(forKey: waiterID), let entry = entries[key] else { return }
        if entry.waiters.isEmpty {
            entries[key] = nil
            entry.task.cancel()
        } else if let maxPriority = entry.waiters.values.lazy.map(\.priority).max() {
            entry.priorityHandle.setPriority(maxPriority)
        }
        waiter.continuation.resume(throwing: CancellationError())
    }
    private func elapsedMilliseconds(since startedAt: Date) -> Int {
        max(0, Int((Date().timeIntervalSince(startedAt) * 1_000).rounded()))
    }
}

nonisolated final class BiliPlaybackNetworkSessionLease: Sendable {
    let session: URLSession
    init(session: URLSession) { self.session = session }
    deinit { session.finishTasksAndInvalidate() }
}

nonisolated final class BiliPlaybackNetworkSessionPool: Sendable {
    private struct State: Sendable {
        var dataSession: BiliPlaybackNetworkSessionLease
        var probeSession: BiliPlaybackNetworkSessionLease
    }
    static let shared = BiliPlaybackNetworkSessionPool()
    private let dataSessionFactory: @Sendable () -> URLSession
    private let probeSessionFactory: @Sendable () -> URLSession
    private let state: OSAllocatedUnfairLock<State>
    init(
        dataSessionFactory: @escaping @Sendable () -> URLSession = { BiliURLSessionFactory.makePlaybackDataSession() },
        probeSessionFactory: @escaping @Sendable () -> URLSession = { BiliURLSessionFactory.makePlaybackProbeSession() }
    ) {
        self.dataSessionFactory = dataSessionFactory
        self.probeSessionFactory = probeSessionFactory
        self.state = OSAllocatedUnfairLock(
            initialState: State(
                dataSession: BiliPlaybackNetworkSessionLease(session: dataSessionFactory()),
                probeSession: BiliPlaybackNetworkSessionLease(session: probeSessionFactory())))
    }
    func playbackDataSessionLease() -> BiliPlaybackNetworkSessionLease { state.withLock { $0.dataSession } }
    func playbackProbeSessionLease() -> BiliPlaybackNetworkSessionLease { state.withLock { $0.probeSession } }
    func refreshForNetworkPathChange() {
        let nextData = BiliPlaybackNetworkSessionLease(session: dataSessionFactory())
        let nextProbe = BiliPlaybackNetworkSessionLease(session: probeSessionFactory())
        let retired = state.withLock { s in
            let old = (s.dataSession, s.probeSession)
            s.dataSession = nextData
            s.probeSession = nextProbe
            return old
        }
        withExtendedLifetime(retired) {}
    }
}
