import AVFoundation
import AVKit
import CoreImage
import CryptoKit
import Darwin
import Network
import OSLog
import SwiftUI
import UIKit

nonisolated final class LocalHLSSharedListenerHub: @unchecked Sendable {
    static let shared = LocalHLSSharedListenerHub()
    let queue = DispatchQueue(label: "cc.bili.local-hls-hub", qos: .userInitiated)
    private struct RegistryState {
        var listeningPort: UInt16?
        var needsLivenessProbeBeforeReuse = false
        var sessions: [String: LocalHLSProxyServer] = [:]
    }
    private let registryLock = OSAllocatedUnfairLock(initialState: RegistryState())
    private var listener: NWListener?
    private var isStartingListener = false
    private var pendingReadyContinuations: [CheckedContinuation<UInt16, Error>] = []
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private var connectionSessionIDs: [ObjectIdentifier: String] = [:]

    static func isLoopbackPortAcceptingConnections(_ port: UInt16, timeoutMilliseconds: Int32 = 120) -> Bool {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let connectResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if connectResult == 0 { return true }
        guard errno == EINPROGRESS else { return false }
        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let pollResult = Darwin.poll(&pfd, 1, timeoutMilliseconds)
        guard pollResult > 0, (pfd.revents & Int16(POLLOUT)) != 0 else { return false }
        var socketError: Int32 = 0
        var errorLength = socklen_t(MemoryLayout<Int32>.size)
        let optResult = Darwin.getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &errorLength)
        return optResult == 0 && socketError == 0
    }

    func prewarm() {
        Task.detached(priority: .utility) {
            _ = try? await self.ensureListeningPort()
        }
    }

    func handleAppDidEnterBackground() {
        queue.async {
            let hasNoSessions = self.registryLock.withLock { state -> Bool in
                state.needsLivenessProbeBeforeReuse = true
                return state.sessions.isEmpty
            }
            if hasNoSessions {
                self.teardownListenerLocked(error: CancellationError(), cancelsConnections: true)
            }
        }
    }

    func handleAppWillEnterForeground() {
        queue.async {
            let hasNoSessions = self.registryLock.withLock { state -> Bool in
                state.needsLivenessProbeBeforeReuse = true
                return state.sessions.isEmpty
            }
            if hasNoSessions {
                self.teardownListenerLocked(error: CancellationError(), cancelsConnections: true)
                self.prewarm()
            }
        }
    }

    func markNeedsLivenessProbe() {
        registryLock.withLock { $0.needsLivenessProbeBeforeReuse = true }
    }

    func resetListener(reason: String) {
        queue.async {
            PlayerMetricsLog.logger.info("hlsProxySharedListenerReset reason=\(reason, privacy: .public)")
            self.teardownListenerLocked(error: CancellationError(), cancelsConnections: true)
        }
    }

    func resetListenerAndWait(reason: String) async {
        await withCheckedContinuation { continuation in
            queue.async {
                PlayerMetricsLog.logger.info("hlsProxySharedListenerReset reason=\(reason, privacy: .public)")
                self.teardownListenerLocked(error: CancellationError(), cancelsConnections: true)
                continuation.resume()
            }
        }
    }

    func debugSnapshot() -> (port: UInt16?, sessionCount: Int, needsProbe: Bool) {
        registryLock.withLock { ($0.listeningPort, $0.sessions.count, $0.needsLivenessProbeBeforeReuse) }
    }

    private func teardownListenerLocked(error: Error?, cancelsConnections: Bool) {
        let oldListener = self.listener
        self.listener = nil
        self.isStartingListener = false
        self.registryLock.withLock { state in
            state.listeningPort = nil
            state.needsLivenessProbeBeforeReuse = false
        }
        oldListener?.stateUpdateHandler = nil
        oldListener?.newConnectionHandler = nil
        oldListener?.cancel()
        if cancelsConnections {
            let connections = Array(self.activeConnections.values)
            self.activeConnections.removeAll()
            self.connectionSessionIDs.removeAll()
            connections.forEach { $0.cancel() }
        }
        if let error {
            self.failPendingContinuations(error)
        }
    }

    func ensureListeningPort() async throws -> UInt16 {
        let probeCandidate: UInt16? = registryLock.withLock { state in
            if let port = state.listeningPort, state.needsLivenessProbeBeforeReuse {
                return port
            }
            return nil
        }
        let probeIsAlive: Bool?
        if let port = probeCandidate {
            probeIsAlive = await Task.detached(priority: .userInitiated) {
                Self.isLoopbackPortAcceptingConnections(port)
            }.value
        } else {
            probeIsAlive = nil
        }
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                if let probedPort = probeCandidate, let isAlive = probeIsAlive {
                    let currentPort = self.registryLock.withLock { $0.listeningPort }
                    if currentPort == probedPort {
                        if isAlive {
                            self.registryLock.withLock { $0.needsLivenessProbeBeforeReuse = false }
                        } else {
                            PlayerMetricsLog.logger.error(
                                "hlsProxySharedListenerDefunct port=\(probedPort, privacy: .public)")
                            self.teardownListenerLocked(error: nil, cancelsConnections: true)
                        }
                    }
                }
                if let listeningPort = self.registryLock.withLock({ $0.listeningPort }) {
                    continuation.resume(returning: listeningPort)
                    return
                }
                self.pendingReadyContinuations.append(continuation)
                guard !self.isStartingListener else { return }
                do {
                    let listener = try NWListener(using: HLSLoopbackEndpointPolicy.tcpListenerParameters(), on: .any)
                    self.listener = listener
                    self.isStartingListener = true
                    listener.stateUpdateHandler = { [weak self] state in
                        guard let self, self.listener === listener else { return }
                        switch state {
                        case .ready:
                            guard let port = listener.port?.rawValue else {
                                self.teardownListenerLocked(
                                    error: PlayerEngineError.unsupportedMedia, cancelsConnections: true)
                                return
                            }
                            self.isStartingListener = false
                            self.registryLock.withLock { registry in
                                registry.listeningPort = port
                                registry.needsLivenessProbeBeforeReuse = false
                            }
                            let waiters = self.pendingReadyContinuations
                            self.pendingReadyContinuations.removeAll()
                            waiters.forEach { $0.resume(returning: port) }
                        case .waiting(let error):
                            PlayerMetricsLog.logger.error(
                                "hlsProxySharedListenerWaiting error=\(error.localizedDescription, privacy: .public)")
                            self.teardownListenerLocked(error: error, cancelsConnections: true)
                        case .failed(let error):
                            PlayerMetricsLog.logger.error(
                                "hlsProxySharedListenerFailed error=\(error.localizedDescription, privacy: .public)")
                            self.teardownListenerLocked(error: error, cancelsConnections: true)
                        case .cancelled:
                            self.teardownListenerLocked(error: CancellationError(), cancelsConnections: false)
                        default:
                            break
                        }
                    }
                    listener.newConnectionHandler = { [weak self] connection in
                        self?.handleConnection(connection)
                    }
                    listener.start(queue: self.queue)
                } catch {
                    self.teardownListenerLocked(error: error, cancelsConnections: false)
                }
            }
        }
    }

    func registerSession(_ server: LocalHLSProxyServer, sessionID: String) async throws -> URL {
        let port = try await ensureListeningPort()
        guard let baseURL = LocalHLSSessionPathRouter.baseURL(port: port, sessionID: sessionID) else {
            throw PlayerEngineError.unsupportedMedia
        }
        registryLock.withLock { $0.sessions[sessionID] = server }
        return baseURL
    }

    func registerSessionSynchronouslyIfReady(_ server: LocalHLSProxyServer, sessionID: String) -> URL? {
        registryLock.withLock { state in
            guard let port = state.listeningPort, !state.needsLivenessProbeBeforeReuse,
                let baseURL = LocalHLSSessionPathRouter.baseURL(port: port, sessionID: sessionID)
            else { return nil }
            state.sessions[sessionID] = server
            return baseURL
        }
    }

    func unregisterSession(sessionID: String) {
        registryLock.withLock { $0.sessions[sessionID] = nil }
        queue.async {
            let matchingIDs = self.connectionSessionIDs.compactMap { id, owner in
                owner == sessionID ? id : nil
            }
            for id in matchingIDs {
                self.connectionSessionIDs[id] = nil
                if let connection = self.activeConnections.removeValue(forKey: id) {
                    connection.cancel()
                }
            }
        }
    }

    func isConnectionActive(_ identifier: ObjectIdentifier) -> Bool {
        activeConnections[identifier] != nil
    }

    func resumeKeepAlive(connection: NWConnection, trailingData: Data) {
        queue.async {
            guard self.isConnectionActive(ObjectIdentifier(connection)) else {
                connection.cancel()
                return
            }
            self.continueReceiving(from: connection, bufferedData: trailingData)
        }
    }

    private func failPendingContinuations(_ error: Error) {
        let waiters = pendingReadyContinuations
        pendingReadyContinuations.removeAll()
        waiters.forEach { $0.resume(throwing: error) }
    }

    private func handleConnection(_ connection: NWConnection) {
        guard HLSLoopbackEndpointPolicy.allows(connection.endpoint) else {
            PlayerMetricsLog.logger.error(
                "hlsProxyRejectedNonLoopback endpoint=\(String(describing: connection.endpoint), privacy: .private)")
            connection.cancel()
            return
        }
        let identifier = ObjectIdentifier(connection)
        activeConnections[identifier] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .cancelled, .failed:
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    self.activeConnections[identifier] = nil
                    let sessionID = self.connectionSessionIDs.removeValue(forKey: identifier)
                    if let sessionID, let session = self.registryLock.withLock({ $0.sessions[sessionID] }) {
                        session.cancelActiveRequest(for: identifier)
                    }
                    #if DEBUG
                        let activeSessions = self.registryLock.withLock { Array($0.sessions.values) }
                        for session in activeSessions {
                            session.recoveryScope.connectionClosed(identifier)
                        }
                    #endif
                }
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveRequest(from: connection, accumulatedData: Data())
    }

    private func receiveRequest(from connection: NWConnection, accumulatedData: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) {
            [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            var requestData = accumulatedData
            if let data { requestData.append(data) }
            if let headerEndRange = requestData.range(of: Data("\r\n\r\n".utf8)) {
                let singleRequestData = Data(requestData[..<headerEndRange.upperBound])
                let trailingData = Data(requestData[headerEndRange.upperBound...])
                self.dispatchRequest(to: connection, requestData: singleRequestData, trailingData: trailingData)
            } else if isComplete && requestData.isEmpty {
                connection.cancel()
            } else if isComplete || requestData.count > 64 * 1024 {
                self.sendHubError(400, reason: "Bad Request", to: connection)
            } else {
                self.receiveRequest(from: connection, accumulatedData: requestData)
            }
        }
    }

    private func continueReceiving(from connection: NWConnection, bufferedData: Data) {
        guard isConnectionActive(ObjectIdentifier(connection)) else {
            connection.cancel()
            return
        }
        if let headerEndRange = bufferedData.range(of: Data("\r\n\r\n".utf8)) {
            let singleRequestData = Data(bufferedData[..<headerEndRange.upperBound])
            let remainingData = Data(bufferedData[headerEndRange.upperBound...])
            dispatchRequest(to: connection, requestData: singleRequestData, trailingData: remainingData)
            return
        }
        receiveRequest(from: connection, accumulatedData: bufferedData)
    }

    private func dispatchRequest(to connection: NWConnection, requestData: Data, trailingData: Data = Data()) {
        guard let request = HLSProxyRequest(data: requestData) else {
            PlayerMetricsLog.logger.error("hlsProxyBadRequest")
            sendHubError(400, reason: "Bad Request", to: connection)
            return
        }
        guard let routed = LocalHLSSessionPathRouter.split(path: request.path),
            let session = registryLock.withLock({ $0.sessions[routed.sessionID] }), !session.isSessionClosed
        else {
            sendHubError(404, reason: "Not Found", to: connection)
            return
        }
        connectionSessionIDs[ObjectIdentifier(connection)] = routed.sessionID
        session.handleRoutedRequest(request, relativePath: routed.relativePath, connection: connection, trailingData: trailingData)
    }

    private func sendHubError(_ statusCode: Int, reason: String, to connection: NWConnection) {
        let errorResponse = HLSProxyHTTPResponseBuilder.errorResponse(statusCode: statusCode, reason: reason)
        var response = HLSProxyHTTPResponse(
            statusLine: errorResponse.response.statusLine, headers: errorResponse.response.headers
        ).headerData
        response.append(errorResponse.body)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }
}

nonisolated struct HLSActiveRequestRegistry: Sendable {
    private struct Entry: Sendable {
        let id: UUID
        var task: Task<Void, Never>?
    }
    private(set) var isClosed = false
    private var entries: [ObjectIdentifier: Entry] = [:]

    var activeCount: Int { entries.count }

    mutating func reserve(connectionID: ObjectIdentifier, requestID: UUID)
        -> (shouldLaunch: Bool, previousTask: Task<Void, Never>?)
    {
        guard !isClosed else { return (false, nil) }
        let previous = entries.updateValue(Entry(id: requestID, task: nil), forKey: connectionID)?.task
        return (true, previous)
    }

    mutating func attach(_ task: Task<Void, Never>, connectionID: ObjectIdentifier, requestID: UUID) -> Bool {
        guard !isClosed, entries[connectionID]?.id == requestID else { return false }
        entries[connectionID]?.task = task
        return true
    }

    mutating func finish(connectionID: ObjectIdentifier, requestID: UUID) {
        if entries[connectionID]?.id == requestID {
            entries.removeValue(forKey: connectionID)
        }
    }

    mutating func cancel(connectionID: ObjectIdentifier) -> Task<Void, Never>? {
        entries.removeValue(forKey: connectionID)?.task
    }

    mutating func close() -> [Task<Void, Never>] {
        isClosed = true
        let tasks = entries.values.compactMap(\.task)
        entries.removeAll(keepingCapacity: false)
        return tasks
    }
}

nonisolated final class LocalHLSProxyServer: @unchecked Sendable {
    nonisolated final class RemoteDownloadStats: @unchecked Sendable {
        struct Snapshot {
            let bytes, active, peak: Int
        }
        private struct State {
            var bytes = 0
            var active = 0
            var peak = 0
        }
        private let lock = OSAllocatedUnfairLock(initialState: State())
        nonisolated func started() {
            lock.withLock {
                $0.active += 1
                $0.peak = max($0.peak, $0.active)
            }
        }
        nonisolated func finished(bytes: Int) {
            lock.withLock {
                $0.active = max(0, $0.active - 1)
                $0.bytes += max(bytes, 0)
            }
        }
        nonisolated func snapshot() -> Snapshot {
            lock.withLock { Snapshot(bytes: $0.bytes, active: $0.active, peak: $0.peak) }
        }
    }
    nonisolated let downloadStats = RemoteDownloadStats()
    #if DEBUG
        let recoveryScope = RecoveryRangeScope()
    #endif
    nonisolated struct SegmentCachePolicy: Equatable, Sendable {
        let storagePolicy: VideoRangeCacheStoragePolicy
        let streamingCacheLimitBytes: Int64
    }
    nonisolated static let maxStreamingCacheBytes: Int64 = 24 * 1024 * 1024
    /// Matches `VideoRangeStreamCacheCollector`'s in-memory threshold (`1.5 MB`) so sequential
    /// non-startup segments (`segment-2.m4s+`) never spill to temp files or trigger disk writes.
    nonisolated static let maxNonStartupMemoryOnlyStreamingCacheBytes: Int64 = 1_500_000
    nonisolated static func segmentCachePolicy(for path: String) -> SegmentCachePolicy {
        if isStartupCriticalMediaPath(path) {
            return SegmentCachePolicy(
                storagePolicy: .memoryAndDisk,
                streamingCacheLimitBytes: Self.maxStreamingCacheBytes)
        }
        return SegmentCachePolicy(
            storagePolicy: .memoryOnly,
            streamingCacheLimitBytes: Self.maxNonStartupMemoryOnlyStreamingCacheBytes)
    }
    nonisolated(unsafe) private var headers: [String: String]
    nonisolated(unsafe) private var metricsID: String?
    private let sessionID = String(UUID().uuidString.prefix(8))
    private let hub = LocalHLSSharedListenerHub.shared
    private let queue: DispatchQueue
    private let failureStore = HLSProxyFailureStore()
    nonisolated(unsafe) private var remoteFailureHandler: HLSRemoteFailureHandler?
    private struct RouteTableState {
        var routes: [String: HLSProxyRoute] = [:]
        var dynamicSegmentTracks: [String: HLSDynamicSegmentTrack] = [:]
        var isStarted = false
        var isClosed = false
    }
    private let routeTableLock = OSAllocatedUnfairLock(initialState: RouteTableState())
    private let requestCountsLock = OSAllocatedUnfairLock(initialState: (total: 0, manifests: 0))
    nonisolated var isSessionClosed: Bool { routeTableLock.withLock { $0.isClosed } }
    // 启动期（首帧前）让任意媒体段（含恢复位置 segment-N）都享受 CDN 对冲；
    // 首帧后切换为实时 Deadline 感知模式，仅在 Seek 或低缓冲/高倍速即将追上缓冲边界时精准救场。
    nonisolated private let activeRequests = OSAllocatedUnfairLock(initialState: HLSActiveRequestRegistry())
    nonisolated private let startupMediaHedgeState = OSAllocatedUnfairLock(initialState: true)
    nonisolated private let startupStreamingPrefetchSlot = HLSStartupPrefetchedStreamSlot()
    nonisolated private let playbackTransferState = OSAllocatedUnfairLock(
        initialState: HLSPlaybackTransferSnapshot.startupDefault)
    nonisolated var isStartupMediaHedgeActive: Bool { startupMediaHedgeState.withLock { $0 } }
    nonisolated func installStartupStreamingPrefetch(_ prefetch: HLSStartupPrefetchedStream) {
        guard !isSessionClosed else {
            prefetch.cancelIfUnclaimed()
            return
        }
        startupStreamingPrefetchSlot.install(prefetch)
    }
    nonisolated func endStartupMediaHedge() {
        startupMediaHedgeState.withLock { $0 = false }
        startupStreamingPrefetchSlot.cancelIfUnclaimed()
        playbackTransferState.withLock { state in
            state = HLSPlaybackTransferSnapshot(
                bufferAheadSeconds: state.bufferAheadSeconds,
                playbackRate: state.playbackRate,
                isSeeking: state.isSeeking,
                isStartupPending: false,
                updatedAt: CACurrentMediaTime())
        }
    }
    nonisolated func updatePlaybackTransferState(bufferAheadSeconds: Double, playbackRate: Double, isSeeking: Bool) {
        let isStartupPending = startupMediaHedgeState.withLock { $0 }
        playbackTransferState.withLock { state in
            state = HLSPlaybackTransferSnapshot(
                bufferAheadSeconds: max(bufferAheadSeconds, 0),
                playbackRate: max(playbackRate, 0.5),
                isSeeking: isSeeking,
                isStartupPending: isStartupPending,
                updatedAt: CACurrentMediaTime())
        }
    }
    nonisolated func playbackTransferSnapshot() -> HLSPlaybackTransferSnapshot {
        playbackTransferState.withLock { $0 }
    }
    nonisolated private init(headers: [String: String], metricsID: String?, onRemoteFailure: HLSRemoteFailureHandler?)
        throws {
        self.headers = headers
        self.metricsID = metricsID
        self.remoteFailureHandler = onRemoteFailure
        self.queue = hub.queue
    }
    nonisolated private func attachActiveRequestTask(
        _ task: Task<Void, Never>, connectionID: ObjectIdentifier, requestID: UUID
    ) {
        let attached = activeRequests.withLock {
            $0.attach(task, connectionID: connectionID, requestID: requestID)
        }
        if !attached { task.cancel() }
    }
    nonisolated private func finishActiveRequestTask(connectionID: ObjectIdentifier, requestID: UUID) {
        activeRequests.withLock { $0.finish(connectionID: connectionID, requestID: requestID) }
    }
    nonisolated func cancelActiveRequest(for connectionID: ObjectIdentifier) {
        let task = activeRequests.withLock { $0.cancel(connectionID: connectionID) }
        task?.cancel()
    }
    nonisolated private func cancelAllActiveRequests() {
        let tasks = activeRequests.withLock { $0.close() }
        tasks.forEach { $0.cancel() }
    }
    deinit {
        cancelAllActiveRequests()
        startupStreamingPrefetchSlot.cancelIfUnclaimed()
        hub.unregisterSession(sessionID: sessionID)
    }
    nonisolated func stop() {
        cancelAllActiveRequests()
        startupStreamingPrefetchSlot.cancelIfUnclaimed()
        let shouldLogCounts = routeTableLock.withLock { state -> Bool in
            let wasActive = !state.isClosed && state.isStarted
            state.isClosed = true
            state.isStarted = false
            state.routes.removeAll(keepingCapacity: false)
            state.dynamicSegmentTracks.removeAll(keepingCapacity: false)
            return wasActive
        }
        hub.unregisterSession(sessionID: sessionID)
        if shouldLogCounts {
            let counts = requestCountsLock.withLock { $0 }
            PlayerMetricsLog.logger.info(
                "[DASH-HLS] localhost requests total=\(counts.total, privacy: .public) manifests=\(counts.manifests, privacy: .public)"
            )
        }
    }
    nonisolated static func make(
        headers: [String: String], metricsID: String? = nil, onRemoteFailure: HLSRemoteFailureHandler? = nil
    ) throws -> LocalHLSProxyServer {
        try LocalHLSProxyServer(headers: headers, metricsID: metricsID, onRemoteFailure: onRemoteFailure)
    }
    nonisolated func updateMetricsID(_ metricsID: String?) {
        queue.async { [weak self] in self?.metricsID = metricsID }
    }
    nonisolated func requestCountSnapshot() -> (total: Int, manifests: Int) {
        requestCountsLock.withLock { $0 }
    }
    nonisolated func updateHeaders(_ headers: [String: String]) {
        queue.async { [weak self] in self?.headers = headers }
    }
    nonisolated func updateRemoteFailureHandler(_ handler: HLSRemoteFailureHandler?) {
        queue.async { [weak self] in self?.remoteFailureHandler = handler }
    }
    nonisolated func recentRemoteFailureReason() -> HLSBridgeFailureReason? { failureStore.recentReason() }
    nonisolated private func notifyRemoteFailure(_ reason: HLSBridgeFailureReason) {
        guard let remoteFailureHandler else { return }
        Task { @MainActor in remoteFailureHandler(reason) }
    }
    nonisolated func start(renderPlaylists: @escaping @Sendable (URL) -> HLSBridgeRenderedPlaylists) async throws
        -> HLSBridgeRenderedPlaylists {
        let baseURL = try await hub.registerSession(self, sessionID: sessionID)
        let renderedPlaylists = renderPlaylists(baseURL)
        let didInstall = routeTableLock.withLock { state -> Bool in
            guard !state.isClosed, !state.isStarted else { return false }
            state.isStarted = true
            state.routes = renderedPlaylists.routes
            state.dynamicSegmentTracks = renderedPlaylists.dynamicSegmentTracks
            return true
        }
        guard didInstall else {
            hub.unregisterSession(sessionID: sessionID)
            throw PlayerEngineError.unsupportedMedia
        }
        return renderedPlaylists
    }
    nonisolated func startSynchronouslyIfReady(
        renderPlaylists: (URL) -> HLSBridgeRenderedPlaylists
    ) -> HLSBridgeRenderedPlaylists? {
        guard let baseURL = hub.registerSessionSynchronouslyIfReady(self, sessionID: sessionID) else { return nil }
        let renderedPlaylists = renderPlaylists(baseURL)
        let didInstall = routeTableLock.withLock { state -> Bool in
            guard !state.isClosed, !state.isStarted else { return false }
            state.isStarted = true
            state.routes = renderedPlaylists.routes
            state.dynamicSegmentTracks = renderedPlaylists.dynamicSegmentTracks
            return true
        }
        guard didInstall else {
            hub.unregisterSession(sessionID: sessionID)
            return nil
        }
        return renderedPlaylists
    }
    nonisolated func resolveRoute(for relativePath: String) -> HLSProxyRoute? {
        routeTableLock.withLock { state in
            if let staticRoute = state.routes[relativePath] {
                return staticRoute
            }
            guard let parsed = HLSDynamicSegmentRouteParser.parse(relativePath),
                let track = state.dynamicSegmentTracks[parsed.trackPrefix]
            else { return nil }
            return track.route(forSegmentIndex: parsed.segmentIndex)
        }
    }
    nonisolated private func continueReceiving(from connection: NWConnection, bufferedData: Data) {
        hub.resumeKeepAlive(connection: connection, trailingData: bufferedData)
    }
    nonisolated func handleRoutedRequest(
        _ originalRequest: HLSProxyRequest, relativePath: String, connection: NWConnection,
        trailingData: Data = Data()
    ) {
        let request = originalRequest
        let connectionID = ObjectIdentifier(connection)
        let requestStart = CACurrentMediaTime()
        guard request.method == "GET" || request.method == "HEAD" else {
            PlayerMetricsLog.logger.error(
                "hlsProxyMethodRejected method=\(request.method, privacy: .public) path=\(relativePath, privacy: .public)"
            )
            sendError(405, reason: "Method Not Allowed", to: connection)
            return }
        guard let route = resolveRoute(for: relativePath) else {
            PlayerMetricsLog.logger.error(
                "hlsProxyRouteMiss method=\(request.method, privacy: .public) path=\(request.path, privacy: .public)")
            sendError(404, reason: "Not Found", to: connection)
            return }
        let isManifest = request.path.hasSuffix(".m3u8")
        requestCountsLock.withLock { counts in
            counts.total += 1
            if isManifest { counts.manifests += 1 }
        }
        switch route {
        case .data(let data, let contentType): PlayerMetricsLog.logger.debug(
                "hlsProxyServeData method=\(request.method, privacy: .public) path=\(request.path, privacy: .public) type=\(contentType, privacy: .public) bytes=\(data.count, privacy: .public)"
            )
            sendData(data, contentType: contentType, request: request, to: connection,
                closesConnection: request.shouldCloseConnection, trailingData: trailingData)
            Task.detached(priority: .utility) { [metricsID] in
                await HLSProxyStartupMetrics.shared.record(metricsID: metricsID, path: request.path, bytes: data.count,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: requestStart), source: "data")
            }
        case .remoteByteRange(let url, let fallbackURLs, let sourceRange, let contentType, let transform,
            let bandwidth):
            let requestID = UUID()
            let reservation = activeRequests.withLock {
                $0.reserve(connectionID: connectionID, requestID: requestID)
            }
            reservation.previousTask?.cancel()
            guard reservation.shouldLaunch else {
                connection.cancel()
                return
            }
            let task = Task.detached(priority: .userInitiated) { [headers] in
                defer { self.finishActiveRequestTask(connectionID: connectionID, requestID: requestID) }
                await self.serveRemoteByteRange(
                    url: url, fallbackURLs: fallbackURLs, sourceRange: sourceRange, contentType: contentType,
                    transform: transform, trackBitrateBps: bandwidth, request: request, headers: headers,
                    connectionID: connectionID, to: connection, trailingData: trailingData)
            }
            attachActiveRequestTask(task, connectionID: connectionID, requestID: requestID)
        }
    }
    nonisolated private func enqueueSendData(
        _ data: Data, contentType: String, request: HLSProxyRequest, totalLength: Int64, servedRange: HTTPByteRange?,
        connectionID: ObjectIdentifier, to connection: NWConnection, trailingData: Data) {
        queue.async {
            guard self.isConnectionActive(connectionID) else {
                connection.cancel()
                return
            }
            self.sendData(
                data, contentType: contentType, request: request, totalLength: totalLength, servedRange: servedRange,
                to: connection, closesConnection: request.shouldCloseConnection, trailingData: trailingData)
        }
    }
    nonisolated private func continueConnectionIfKeptAlive(
        _ keptAlive: Bool, connectionID: ObjectIdentifier, connection: NWConnection, trailingData: Data) {
        guard keptAlive else { return }
        queue.async { [weak self] in
            guard let self, self.isConnectionActive(connectionID) else {
                connection.cancel()
                return }
            self.continueReceiving(from: connection, bufferedData: trailingData)
        }
    }
    nonisolated private func recordProxyRangeMetrics(
        path: String, cacheSource: String, startupSource: String?, bytes: Int, elapsedMilliseconds: Double,
        traceSource: String? = nil, traceBytes: Int? = nil, cdnHost: String? = nil, includesTraceElapsed: Bool = true
    ) async {
        await HLSProxyCacheMetrics.shared.record(metricsID: metricsID, path: path, source: cacheSource, bytes: bytes,
            elapsedMilliseconds: elapsedMilliseconds)
        if let startupSource {
            await HLSProxyStartupMetrics.shared.record(
                metricsID: metricsID, path: path, bytes: bytes, elapsedMilliseconds: elapsedMilliseconds,
                source: startupSource)
        }
        #if DEBUG
            if let traceSource, let media = Self.startupRangeLabel(for: path), let metricsID {
                var fields = ["source": traceSource, "bytes": String(traceBytes ?? bytes)]
                if let cdnHost {
                    fields["cdn"] = RelatedPrefetchDiagnostics.cdnHostLabel(cdnHost)
                } else { fields["ttfbMs"] = "-" }
                if includesTraceElapsed { fields["elapsedMs"] = String(format: "%.1f", elapsedMilliseconds) }
                PlayerMetricsLog.enqueueStartupTraceEvent(
                    metricsID: metricsID, event: "\(media)RangeComplete", fields: fields, kind: .manifestStage)
            }
        #endif
    }
    nonisolated private func serveRemoteByteRange(
        url: URL, fallbackURLs: [URL], sourceRange: HTTPByteRange, contentType: String,
        transform: HLSMediaSegmentTransform?, trackBitrateBps: Int = 0, request: HLSProxyRequest,
        headers: [String: String], connectionID: ObjectIdentifier, to connection: NWConnection,
        trailingData: Data = Data()) async {
        let start = CACurrentMediaTime()
        let resolvedRange = request.range?.clamped(toLength: sourceRange.length)
        let fetchRange: HTTPByteRange = if transform != nil {
                sourceRange
            } else if let resolvedRange {
                HTTPByteRange(start: sourceRange.start + resolvedRange.start,
                    endInclusive: sourceRange.start + resolvedRange.endInclusive)
            } else { sourceRange }
        let sourceURLs = ([url] + fallbackURLs).removingDuplicates()
        if request.path.contains("/media/video/segment-"), !request.path.contains("/segment-0.m4s") {
            startupStreamingPrefetchSlot.cancelIfUnclaimed()
        }
        #if DEBUG
            let recoveryTicket = recoveryScope.begin(identity: RecoveryRangeScope.identity(
                    url: url, track: request.path.contains("/media/audio/") ? "audio" : "video", range: fetchRange),
                origin: "player")
            let recoveryRequestID = recoveryTicket?.requestID
            recoveryScope.associateConnection(connectionID, requestID: recoveryRequestID)
            defer { recoveryScope.event(recoveryTicket, "rangeEnded") }
            if let media = Self.startupRangeLabel(for: request.path), let metricsID {
                PlayerMetricsLog.enqueueStartupTraceEvent(metricsID: metricsID, event: "\(media)RangeRequested",
                    fields: ["source": "pending", "requestedBytes": String(fetchRange.length),
                        "cdn": RelatedPrefetchDiagnostics.cdnHostLabel(url.host),
                        "rangeKind": request.path.hasSuffix("/init.mp4") ? "initialization"
                            : (request.path.contains("/segment-0.m4s") ? "firstMediaSegment" : "other"),
                    ], kind: .manifestStage)
            }
        #else
            let recoveryRequestID: String? = nil
        #endif
        let startupMetricsID = metricsID
        if let cached = await cachedRange(fetchRange, sourceURLs: sourceURLs, transform: transform) {
            #if DEBUG
                recoveryScope.event(recoveryTicket, "rangeFirstByte", source: "cache", bytes: cached.count)
                recoveryScope.event(recoveryTicket, "rangeComplete", source: "cache", bytes: cached.count)
            #endif
            let responseData = responseData(from: cached, servedRange: resolvedRange, transform: transform)
            let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: start)
            PlayerMetricsLog.logger.info(
                "hlsProxyRangeCacheHit path=\(request.path, privacy: .public) bytes=\(responseData.count, privacy: .public) elapsedMs=\(elapsedMilliseconds, format: .fixed(precision: 1), privacy: .public)"
            )
            await recordProxyRangeMetrics(
                path: request.path, cacheSource: "cache", startupSource: "cache", bytes: responseData.count,
                elapsedMilliseconds: elapsedMilliseconds, traceSource: "mediaCache")
            enqueueSendData(responseData, contentType: contentType, request: request, totalLength: sourceRange.length,
                servedRange: resolvedRange, connectionID: connectionID, to: connection, trailingData: trailingData)
            return }
        do {
            let fetchStart = CACurrentMediaTime()
            let transferSnapshot = playbackTransferSnapshot()
            let isAudioRequest = request.path.contains("/media/audio/")
            let requestPriority: HLSRequestPriorityScheduler.PriorityClass =
                request.path.hasSuffix("/init.mp4") ? .critical : .urgent
            downloadStats.started()
            defer { downloadStats.finished(bytes: Int(clamping: fetchRange.length)) }
            if shouldStreamRemoteRange(request: request, range: fetchRange, transform: transform) {
                try await HLSRequestPriorityScheduler.shared.withPermit(
                    priority: requestPriority, isAudio: isAudioRequest,
                    deadlineSeconds: transferSnapshot.effectiveDeadlineSeconds
                ) {
                    #if DEBUG
                        try await RecoveryRangeTaskContext.$current.withValue(recoveryTicket.map { .init(ticket: $0) }) {
                            try await streamRemoteByteRange(
                                fetchRange, from: sourceURLs, primaryURL: url, contentType: contentType,
                                transform: transform, trackBitrateBps: trackBitrateBps, request: request,
                                headers: headers, totalLength: sourceRange.length, servedRange: resolvedRange,
                                connectionID: connectionID, to: connection, trailingData: trailingData,
                                recoveryRequestID: recoveryRequestID)
                        }
                    #else
                        try await streamRemoteByteRange(
                            fetchRange, from: sourceURLs, primaryURL: url, contentType: contentType,
                            transform: transform, trackBitrateBps: trackBitrateBps, request: request,
                            headers: headers, totalLength: sourceRange.length, servedRange: resolvedRange,
                            connectionID: connectionID, to: connection, trailingData: trailingData,
                            recoveryRequestID: recoveryRequestID)
                    #endif
                }
                PlayerMetricsLog.logger.info(
                    "hlsProxyRangeStreamed path=\(request.path, privacy: .public) bytes=\(fetchRange.length, privacy: .public) elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: fetchStart), format: .fixed(precision: 1), privacy: .public)"
                )
                return }
            let fetchStrategy = startupFetchStrategy(
                for: request.path, sourceURLCount: sourceURLs.count, isAudio: isAudioRequest,
                transferSnapshot: transferSnapshot)
            let isStartupCritical = Self.isStartupCriticalMediaPath(request.path)
            let fetchEnvironment = PlaybackEnvironment.current
            let remoteRequestPolicy: HLSRemoteByteRangeRequestPolicy
            if isStartupCritical && !fetchEnvironment.shouldPreferConservativePlayback {
                remoteRequestPolicy = .startupIndex(urlCount: sourceURLs.count)
            } else if isStartupCritical, LocalHLSBridge.allowsCellularStartupTailRescue(environment: fetchEnvironment) {
                remoteRequestPolicy = .cellularStartupIndex(urlCount: sourceURLs.count)
            } else {
                remoteRequestPolicy = .default(for: fetchRange)
            }
            let fetchPolicy = HLSBootstrapFetchPolicy(
                fetchStrategy: fetchStrategy, remoteRequestPolicy: remoteRequestPolicy)
            let cachePolicy = Self.segmentCachePolicy(for: request.path)
            let fetchedData: Data = try await HLSRequestPriorityScheduler.shared.withPermit(
                priority: requestPriority, isAudio: isAudioRequest,
                deadlineSeconds: transferSnapshot.effectiveDeadlineSeconds
            ) {
                #if DEBUG
                    let rangeLabel = Self.startupRangeLabel(for: request.path)
                    let onFirstByte: (@Sendable (URL, Int, Double, CFTimeInterval) async -> Void)? = {
                        [recoveryScope] sourceURL, count, ttfb, at in
                        recoveryScope.event(
                            recoveryTicket, "rangeFirstByte", source: "network", bytes: count, host: sourceURL.host, at: at)
                        if let rangeLabel, let startupMetricsID {
                            PlayerMetricsLog.enqueueStartupTraceEvent(
                                metricsID: startupMetricsID, event: "\(rangeLabel)FirstByte", fields: [
                                    "source": "network", "cdn": RelatedPrefetchDiagnostics.cdnHostLabel(sourceURL.host),
                                    "firstByteCount": String(count), "ttfbMs": String(format: "%.1f", ttfb),
                                ], kind: .manifestStage, at: at)
                        }
                    }
                    let onComplete: (@Sendable (VideoRangeCacheFetchSource, URL, Int, Double) async -> Void)? = {
                        [recoveryScope] source, sourceURL, count, elapsed in
                        recoveryScope.event(recoveryTicket, "rangeComplete",
                            source: source == .cache ? "cache" : source == .pending ? "joined" : "network", bytes: count,
                            host: sourceURL.host)
                        if let rangeLabel, let startupMetricsID {
                            let sourceLabel = source == .remote ? "network" : (source == .cache ? "memoryCache" : "joined")
                            PlayerMetricsLog.enqueueStartupTraceEvent(
                                metricsID: startupMetricsID, event: "\(rangeLabel)RangeComplete", fields: [
                                    "source": sourceLabel, "cdn": RelatedPrefetchDiagnostics.cdnHostLabel(sourceURL.host),
                                    "bytes": String(count), "elapsedMs": String(format: "%.1f", elapsed),
                                ], kind: .manifestStage)
                        }
                    }
                    return try await RecoveryRangeTaskContext.$current.withValue(
                        recoveryTicket.map { .init(ticket: $0) }) {
                        try await LocalHLSBridge.fetchByteRange(fetchRange, from: sourceURLs, headers: headers,
                            policy: fetchPolicy, storagePolicy: cachePolicy.storagePolicy,
                            onFirstByte: onFirstByte, onComplete: onComplete)
                    }
                #else
                    return try await LocalHLSBridge.fetchByteRange(
                        fetchRange, from: sourceURLs, headers: headers, policy: fetchPolicy,
                        storagePolicy: cachePolicy.storagePolicy, onFirstByte: nil, onComplete: nil)
                #endif
            }
            let transformedData = transform?.apply(to: fetchedData) ?? fetchedData
            let data = responseData(from: transformedData, servedRange: resolvedRange, transform: transform)
            let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: start)
            PlayerMetricsLog.logger.info(
                "hlsProxyRangeFetched path=\(request.path, privacy: .public) bytes=\(data.count, privacy: .public) fetchMs=\(PlayerMetricsLog.elapsedMilliseconds(since: fetchStart), format: .fixed(precision: 1), privacy: .public) elapsedMs=\(elapsedMilliseconds, format: .fixed(precision: 1), privacy: .public)"
            )
            await recordProxyRangeMetrics(
                path: request.path, cacheSource: "fetch", startupSource: "fetch", bytes: data.count,
                elapsedMilliseconds: elapsedMilliseconds)
            enqueueSendData(data, contentType: contentType, request: request, totalLength: sourceRange.length,
                servedRange: resolvedRange, connectionID: connectionID, to: connection, trailingData: trailingData)
        } catch {
            #if DEBUG
                recoveryScope.event(recoveryTicket, RecoveryTraceDiagnostics.rangeFailureEvent(error))
            #endif
            if Task.isCancelled || error is CancellationError || isSessionClosed {
                queue.async { connection.cancel() }
                return
            }
            let proxyFailure = HLSBridgeRemoteFailure.proxyHTTPStatus(for: error)
            let failureReason = HLSBridgeRemoteFailure.reason(for: error)
            failureStore.record(failureReason)
            notifyRemoteFailure(failureReason)
            PlayerMetricsLog.logger.error(
                "hlsProxyRemoteFetchFailed path=\(request.path, privacy: .public) range=\(fetchRange.start, privacy: .public)-\(fetchRange.endInclusive, privacy: .public) status=\(proxyFailure.statusCode, privacy: .public) url=\(url.absoluteString, privacy: .private) error=\(error.localizedDescription, privacy: .public)"
            )
            queue.async {
                guard self.isConnectionActive(connectionID) else {
                    connection.cancel()
                    return
                }
                self.sendError(proxyFailure.statusCode, reason: proxyFailure.reason, to: connection)
            }
        }
    }
    nonisolated private func responseData(
        from data: Data, servedRange: HTTPByteRange?, transform: HLSMediaSegmentTransform?) -> Data {
        guard transform != nil, let servedRange else { return data }
        guard let lowerBound = Int(exactly: servedRange.start),
            let upperBoundInclusive = Int(exactly: servedRange.endInclusive), lowerBound >= 0,
            upperBoundInclusive >= lowerBound, upperBoundInclusive < data.count else { return Data() }
        return data.subdata(in: lowerBound..<(upperBoundInclusive + 1))
    }
    nonisolated static func deduplicatedCacheLookupURLs(_ sourceURLs: [URL]) -> [URL] {
        var seenIdentities = Set<String>()
        seenIdentities.reserveCapacity(sourceURLs.count)
        var unique: [URL] = []
        unique.reserveCapacity(sourceURLs.count)
        for url in sourceURLs {
            let identity = VideoRangeCache.canonicalMediaIdentity(for: url)
            if seenIdentities.insert(identity).inserted {
                unique.append(url)
            }
        }
        return unique
    }
    nonisolated private func cachedRange(_ range: HTTPByteRange, sourceURLs: [URL], transform: HLSMediaSegmentTransform?
    ) async -> Data? {
        for url in Self.deduplicatedCacheLookupURLs(sourceURLs) {
            if let cached = await VideoRangeCache.shared.data(url: url, range: range) {
                return transform?.apply(to: cached) ?? cached
            }
        }
        return nil
    }
    nonisolated private func startupFetchStrategy(
        for path: String, sourceURLCount: Int = 1, isAudio: Bool = false,
        transferSnapshot: HLSPlaybackTransferSnapshot = .startupDefault
    ) -> HLSByteRangeFetchStrategy {
        let environment = PlaybackEnvironment.current
        let allowsCellularRescue =
            sourceURLCount > 1 && LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment)
        if environment.shouldPreferConservativePlayback && !allowsCellularRescue { return .sequential }
        if !environment.shouldPreferConservativePlayback && path.hasSuffix("/init.mp4") { return .fastFallback }
        if allowsCellularRescue && Self.isStartupCriticalMediaPath(path) { return .fastFallback }
        if HLSTransferPaceMeter.shared.shouldTriggerSteadyStateHedge(
            snapshot: transferSnapshot, sourceURLCount: sourceURLCount, environment: environment, isAudio: isAudio)
        {
            return .fastFallback
        }
        return .sequential
    }
    nonisolated private func shouldStreamRemoteRange(
        request: HLSProxyRequest, range: HTTPByteRange, transform: HLSMediaSegmentTransform?) -> Bool {
        if PlaybackDiagnosticsExperiment.forceNonStreamingRanges { return false }
        guard case nil = request.range else { return false }
        guard request.method == "GET" else { return false }
        if request.path.contains("/media/video") { return range.length > 512 * 1024 }
        return request.path.contains("/media/audio/")
            && (request.path.contains("/segment-0.m4s") || request.path.contains("/segment-1.m4s"))
            && range.length >= 128 * 1024
    }
    nonisolated private func startupChunkSize(for path: String, transform: HLSMediaSegmentTransform?) -> Int {
        if transform != nil { return 16 * 1024 }
        if path.contains("/media/audio/") { return 12 * 1024 }
        if path.contains("/segment-0.m4s") || path.contains("/segment-1.m4s") { return 8 * 1024 }
        return 32 * 1024
    }
    nonisolated private static func isStartupCriticalMediaPath(_ path: String) -> Bool {
        path.hasSuffix("/init.mp4") || path.contains("/segment-0.m4s") || path.contains("/segment-1.m4s")
    }
    nonisolated private static func startupRangeLabel(for path: String) -> String? {
        let track: String
        if path.contains("/media/video/") {
            track = "video"
        } else if path.contains("/media/audio/") {
            track = "audio"
        } else { return nil }
        if path.hasSuffix("/init.mp4") { return "\(track)Init" }
        guard path.contains("/segment-0.m4s") else { return nil }
        if path.contains("/segment-0.m4s") { return "\(track)Media" }
        return nil
    }
    nonisolated static func shouldSessionAvoidSlowStartupHost(
        path: String, elapsedMilliseconds: Double, bytes: Int, sourceURLCount: Int, environment: PlaybackEnvironment
    ) -> Bool {
        let allowsRescue =
            !environment.shouldPreferConservativePlayback
            || LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment)
        guard sourceURLCount > 1, isStartupCriticalMediaPath(path), allowsRescue else {
            return false
        }
        if path.hasSuffix("/init.mp4") {
            let initThreshold: Double = environment.networkClass == .cellular ? 1_100 : 850
            return elapsedMilliseconds >= initThreshold
        }
        let kilobytesPerSecond = bytes > 0 && elapsedMilliseconds > 0
            ? (Double(bytes) / 1024.0) / max(elapsedMilliseconds / 1000.0, 0.001) : 0
        let threshold: Double = path.contains("/segment-0.m4s") ? 2_200 : 2_800
        return elapsedMilliseconds >= threshold && kilobytesPerSecond < 768
    }
    nonisolated static func startupHedgeDelayNanoseconds(
        for environment: PlaybackEnvironment = .current
    ) -> UInt64 {
        switch environment.networkClass {
        case .wifi: return 190_000_000
        case .cellular: return (environment.isLowPowerModeEnabled || environment.isThermallyConstrained)
            ? 520_000_000 : 220_000_000
        case .constrained: return 620_000_000
        case .unknown: return 260_000_000
        }
    }
    nonisolated private static var startupHedgeDelayNanoseconds: UInt64 {
        startupHedgeDelayNanoseconds(for: .current)
    }
    nonisolated private static func isMediaSegmentPath(_ path: String) -> Bool {
        path.contains("/segment-") && path.hasSuffix(".m4s")
    }
    nonisolated static func shouldHedgeStartupRange(
        path: String, sourceURLCount: Int, environment: PlaybackEnvironment, startupMediaHedgeActive: Bool) -> Bool {
        let allowsRescue =
            !environment.shouldPreferConservativePlayback
            || LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment)
        guard sourceURLCount > 1, allowsRescue else { return false }
        // 从头播的 init/seg0/seg1 始终延迟对冲；启动期内（首帧前）恢复位置等
        // 任意媒体段也允许延迟对冲，避免慢 CDN 下单源硬等（正常蜂窝 520ms 延迟，快源零额外流量）。
        return isStartupCriticalMediaPath(path) || (startupMediaHedgeActive && isMediaSegmentPath(path))
    }
    nonisolated private static func slowStartupAvoidanceReason(path: String, elapsedMilliseconds: Double) -> String {
        let bucket: String
        if path.hasSuffix("/init.mp4") {
            bucket = "init"
        } else if path.contains("/segment-0.m4s") {
            bucket = "seg0"
        } else if path.contains("/segment-1.m4s") {
            bucket = "seg1"
        } else { bucket = "startup" }
        return "\(bucket)-slow-\(Int(elapsedMilliseconds.rounded()))ms"
    }
    #if DEBUG
        nonisolated private func makeStreamingFirstByteHandler(
            traceSource: String, path: String, startupMetricsID: String?, recoveryTicket: RecoveryRangeScope.Ticket?
        ) -> (@Sendable (URL, Int, Double, CFTimeInterval) -> Void) {
            let scope = recoveryScope
            return { sourceURL, firstChunkBytes, ttfbMilliseconds, firstByteAt in
                scope.event(
                    recoveryTicket, "rangeFirstByte", source: "network", bytes: firstChunkBytes, host: sourceURL.host,
                    at: firstByteAt)
                if let media = Self.startupRangeLabel(for: path), let startupMetricsID {
                    PlayerMetricsLog.enqueueStartupTraceEvent(metricsID: startupMetricsID, event: "\(media)FirstByte",
                        fields: ["source": traceSource, "cdn": RelatedPrefetchDiagnostics.cdnHostLabel(sourceURL.host),
                            "firstChunkBytes": String(firstChunkBytes),
                            "ttfbMs": String(format: "%.1f", ttfbMilliseconds),], kind: .manifestStage, at: firstByteAt)
                }
            }
        }
    #endif
    nonisolated private func persistUnreservedStreamCachePayload(
        _ cacheData: VideoRangeStreamCachePayload?, url: URL, primaryURL: URL, range: HTTPByteRange, path: String,
        isHedge: Bool, storagePolicy: VideoRangeCacheStoragePolicy
    ) async {
        guard let cacheData else { return }
        let targetURLs = Self.deduplicatedCacheLookupURLs([url, primaryURL])
        guard let firstURL = targetURLs.first else {
            cacheData.cleanup()
            return
        }
        let additionalURLs = Array(targetURLs.dropFirst())
        switch cacheData {
        case .data(let data):
            for targetURL in targetURLs {
                await VideoRangeCache.shared.store(
                    data, url: targetURL, range: range, storagePolicy: storagePolicy)
            }
        case .file(let tempURL):
            guard storagePolicy == .memoryAndDisk else {
                cacheData.cleanup()
                return
            }
            let adopted = await VideoRangeCache.shared.adoptTempFile(
                at: tempURL, url: firstURL, additionalURLs: additionalURLs, range: range)
            if !adopted {
                if isHedge {
                    PlayerMetricsLog.logger.error(
                        "hlsProxyStartupHedgeCacheWriteFailed path=\(path, privacy: .public) error=adoptTempFileFailed"
                    )
                } else {
                    PlayerMetricsLog.logger.error(
                        "hlsProxyRangeStreamCacheWriteFailed path=\(path, privacy: .public) error=adoptTempFileFailed"
                    )
                }
            }
        }
    }
    nonisolated private func streamHedgedStartupRange(
        _ range: HTTPByteRange, canonicalURLs: [URL], sourceURLs: [URL], environment: PlaybackEnvironment,
        primaryURL: URL, contentType: String, transform: HLSMediaSegmentTransform?, request: HLSProxyRequest,
        headers: [String: String], totalLength: Int64, servedRange: HTTPByteRange?, connectionID: ObjectIdentifier,
        to connection: NWConnection, trailingData: Data = Data(), recoveryRequestID: String? = nil) async throws {
        #if DEBUG
            let recoveryTicket = recoveryScope.ticket(for: recoveryRequestID)
        #endif
        let networkClass = environment.networkClass
        let streamStart = CACurrentMediaTime()
        let closesConnection = request.shouldCloseConnection || transform != nil
        let responseHeader = streamingHeaderData(
            contentType: contentType, request: request, responseLength: range.length, totalLength: totalLength,
            servedRange: servedRange, closesConnection: closesConnection)
        let startupMetricsID = metricsID
        #if DEBUG
            let onFirstByteReceived = makeStreamingFirstByteHandler(
                traceSource: "networkHedge", path: request.path, startupMetricsID: startupMetricsID,
                recoveryTicket: recoveryTicket)
        #else
            let onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil
        #endif
        let transferSnapshot = playbackTransferSnapshot()
        let adaptiveHedgeDelay = HLSTransferPaceMeter.shared.adaptiveHedgeDelayNanoseconds(
            baseDelayNanoseconds: Self.startupHedgeDelayNanoseconds(for: environment),
            environment: environment,
            snapshot: transferSnapshot)
        let cachePolicy = Self.segmentCachePolicy(for: request.path)
        let result = try await HLSRemoteRangeStreamer.streamHedged(
            range: range, from: sourceURLs, headers: headers, responseHeader: responseHeader, connection: connection,
            cacheLimit: cachePolicy.streamingCacheLimitBytes,
            startupChunkSize: startupChunkSize(for: request.path, transform: transform), transform: transform,
            closesConnection: closesConnection, hedgeDelayNanoseconds: adaptiveHedgeDelay,
            transferSnapshot: transferSnapshot, environment: environment,
            onFirstByteReceived: onFirstByteReceived) { bytes in
            await HLSProxyStartupMetrics.shared.record(metricsID: startupMetricsID, path: request.path, bytes: bytes,
                elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: streamStart), source: "startupHedge")
        }
        continueConnectionIfKeptAlive(
            result.keptConnectionAlive, connectionID: connectionID, connection: connection, trailingData: trailingData)
        #if DEBUG
            recoveryScope.event(recoveryTicket, "rangeComplete", source: "network", bytes: result.bytesReceived)
            let receivedBytesForDiagnostics: Int? = result.bytesReceived
        #else
            let receivedBytesForDiagnostics: Int? = nil
        #endif
        let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: streamStart)
        let streamedBytes = result.cachePayload?.byteCount ?? Int(range.length)
        let selectedURL = result.sourceURL
        for stalledURL in result.stalledURLs.removingDuplicates() where stalledURL != selectedURL {
            await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                host: stalledURL.host, reason: "midstream-stall", metricsID: metricsID, networkClass: networkClass)
        }
        let shouldAvoidSlowStartupHost = Self.shouldSessionAvoidSlowStartupHost(
            path: request.path, elapsedMilliseconds: elapsedMilliseconds, bytes: streamedBytes,
            sourceURLCount: canonicalURLs.count, environment: environment)
        let allowsSpeedSample =
            result.resumedCount == 0 || result.finalLegBytes >= HLSMidStreamResumePolicy.minimumSpeedSampleBytes
        if allowsSpeedSample {
            await HLSSourcePreferenceCache.shared.recordResult(
                url: selectedURL, for: canonicalURLs, elapsedMilliseconds: elapsedMilliseconds, bytes: Int64(streamedBytes),
                succeeded: true, metricsID: metricsID, networkClass: networkClass)
        }
        if shouldAvoidSlowStartupHost {
            let reason = Self.slowStartupAvoidanceReason(path: request.path, elapsedMilliseconds: elapsedMilliseconds)
            await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                host: selectedURL.host, reason: reason, metricsID: metricsID, networkClass: networkClass)
        } else {
            await HLSSourcePreferenceCache.shared.recordPreferredURL(
                selectedURL, for: canonicalURLs, networkClass: networkClass)
        }
        await recordProxyRangeMetrics(
            path: request.path, cacheSource: "startupHedge", startupSource: "startupHedge", bytes: streamedBytes,
            elapsedMilliseconds: elapsedMilliseconds, traceSource: "startupHedge",
            traceBytes: receivedBytesForDiagnostics, cdnHost: selectedURL.host)
        await persistUnreservedStreamCachePayload(
            result.cachePayload, url: selectedURL, primaryURL: primaryURL, range: range, path: request.path,
            isHedge: true, storagePolicy: cachePolicy.storagePolicy)
        await PlayerMetricsLog.record(.network, metricsID: metricsID ?? request.path, message:
                "deadlineHedge winner=\(selectedURL.host ?? "-") index=\(result.sourceIndex) delay=\(Int(adaptiveHedgeDelay / 1_000_000))ms first=\(Int(result.firstChunkElapsedMilliseconds.rounded()))ms total=\(Int(elapsedMilliseconds.rounded()))ms resumes=\(result.resumedCount)"
        )
    }
    nonisolated private func streamParallelRange(
        _ range: HTTPByteRange, plan: HLSParallelChunkPlan, canonicalURLs: [URL], sourceURLs: [URL],
        environment: PlaybackEnvironment, transferSnapshot: HLSPlaybackTransferSnapshot, primaryURL: URL,
        contentType: String, transform: HLSMediaSegmentTransform?, request: HLSProxyRequest, headers: [String: String],
        totalLength: Int64, servedRange: HTTPByteRange?, connectionID: ObjectIdentifier, to connection: NWConnection,
        trailingData: Data = Data(), recoveryRequestID: String? = nil) async throws {
        #if DEBUG
            let recoveryTicket = recoveryScope.ticket(for: recoveryRequestID)
        #endif
        let networkClass = environment.networkClass
        let streamStart = CACurrentMediaTime()
        let closesConnection = request.shouldCloseConnection || transform != nil
        let responseHeader = streamingHeaderData(
            contentType: contentType, request: request, responseLength: range.length, totalLength: totalLength,
            servedRange: servedRange, closesConnection: closesConnection)
        let startupMetricsID = metricsID
        #if DEBUG
            let onFirstByteReceived = makeStreamingFirstByteHandler(
                traceSource: "parallelRange", path: request.path, startupMetricsID: startupMetricsID,
                recoveryTicket: recoveryTicket)
        #else
            let onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil
        #endif
        let cachePolicy = Self.segmentCachePolicy(for: request.path)
        let result = try await HLSRemoteRangeStreamer.streamParallel(
            range: range, plan: plan, from: sourceURLs, headers: headers, responseHeader: responseHeader,
            connection: connection, cacheLimit: cachePolicy.streamingCacheLimitBytes, transform: transform,
            closesConnection: closesConnection, transferSnapshot: transferSnapshot, environment: environment,
            onFirstByteReceived: onFirstByteReceived) { bytes in
            await HLSProxyStartupMetrics.shared.record(
                metricsID: startupMetricsID, path: request.path, bytes: bytes,
                elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: streamStart), source: "parallelRange")
        }
        continueConnectionIfKeptAlive(
            result.keptConnectionAlive, connectionID: connectionID, connection: connection, trailingData: trailingData)
        #if DEBUG
            recoveryScope.event(recoveryTicket, "rangeComplete", source: "network", bytes: result.bytesReceived)
            let receivedBytesForDiagnostics: Int? = result.bytesReceived
        #else
            let receivedBytesForDiagnostics: Int? = nil
        #endif
        let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: streamStart)
        let streamedBytes = result.cachePayload?.byteCount ?? Int(range.length)
        let resolvedURL = result.finalSourceURL
        for stalledURL in result.stalledURLs.removingDuplicates() where stalledURL != resolvedURL {
            await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                host: stalledURL.host, reason: "parallel-piece-stall", metricsID: metricsID, networkClass: networkClass)
        }
        await HLSSourcePreferenceCache.shared.recordPreferredURL(
            resolvedURL, for: canonicalURLs, networkClass: networkClass)
        await recordProxyRangeMetrics(
            path: request.path, cacheSource: "parallelRange", startupSource: "parallelRange", bytes: streamedBytes,
            elapsedMilliseconds: elapsedMilliseconds, traceSource: "parallelRange",
            traceBytes: receivedBytesForDiagnostics, cdnHost: resolvedURL.host)
        await persistUnreservedStreamCachePayload(
            result.cachePayload, url: resolvedURL, primaryURL: primaryURL, range: range, path: request.path,
            isHedge: false, storagePolicy: cachePolicy.storagePolicy)
        await PlayerMetricsLog.record(
            .network, metricsID: metricsID ?? request.path,
            message:
                "parallelRange pieces=\(plan.pieces.count) conc=\(plan.maxConcurrency) retries=\(result.resumedCount) bytes=\(streamedBytes / 1024)KB total=\(Int(elapsedMilliseconds.rounded()))ms"
        )
    }
    nonisolated private func streamPrefetchedStartupRange(
        _ prefetched: HLSStartupPrefetchedStream, range: HTTPByteRange, canonicalURLs: [URL], sourceURLs: [URL],
        environment: PlaybackEnvironment, transferSnapshot: HLSPlaybackTransferSnapshot, primaryURL: URL,
        contentType: String, transform: HLSMediaSegmentTransform?, request: HLSProxyRequest, headers: [String: String],
        totalLength: Int64, servedRange: HTTPByteRange?, connectionID: ObjectIdentifier, to connection: NWConnection,
        trailingData: Data = Data(), recoveryRequestID: String? = nil) async throws {
        #if DEBUG
            let recoveryTicket = recoveryScope.ticket(for: recoveryRequestID)
        #endif
        let networkClass = environment.networkClass
        let claimTime = CACurrentMediaTime()
        let leadMilliseconds = max((claimTime - prefetched.startedAt) * 1_000, 0)
        let closesConnection = request.shouldCloseConnection || transform != nil
        let responseHeader = streamingHeaderData(
            contentType: contentType, request: request, responseLength: range.length, totalLength: totalLength,
            servedRange: servedRange, closesConnection: closesConnection)
        let startupMetricsID = metricsID
        #if DEBUG
            let onFirstByteReceived = makeStreamingFirstByteHandler(
                traceSource: "startupStreamPrefetch", path: request.path, startupMetricsID: startupMetricsID,
                recoveryTicket: recoveryTicket)
        #else
            let onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil
        #endif
        let alternateURLs = sourceURLs.filter { $0 != prefetched.sourceURL }
        let allowsStartupHedge =
            !alternateURLs.isEmpty
            && (!environment.shouldPreferConservativePlayback
                || LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment))
        let cachePolicy = Self.segmentCachePolicy(for: request.path)
        let result: HLSRemoteRangeStreamer.StreamResult
        if allowsStartupHedge {
            let adaptiveHedgeDelay = HLSTransferPaceMeter.shared.adaptiveHedgeDelayNanoseconds(
                baseDelayNanoseconds: Self.startupHedgeDelayNanoseconds(for: environment),
                environment: environment,
                snapshot: transferSnapshot)
            result = try await HLSRemoteRangeStreamer.streamPrefetchedWithHedge(
                prefetchedStream: prefetched.stream, prefetchedURL: prefetched.sourceURL,
                prefetchedStartedAt: prefetched.startedAt, alternateURLs: alternateURLs, range: range,
                headers: headers, responseHeader: responseHeader, connection: connection,
                cacheLimit: cachePolicy.streamingCacheLimitBytes,
                startupChunkSize: startupChunkSize(for: request.path, transform: transform), transform: transform,
                closesConnection: closesConnection, hedgeDelayNanoseconds: adaptiveHedgeDelay,
                transferSnapshot: transferSnapshot, environment: environment,
                onFirstByteReceived: onFirstByteReceived) { bytes in
                await HLSProxyStartupMetrics.shared.record(
                    metricsID: startupMetricsID, path: request.path, bytes: bytes,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: claimTime),
                    source: "startupStreamPrefetch")
            }
        } else {
            let handoffTransport = HLSStartupPrefetchedLegTransport(initialStream: prefetched.stream)
            result = try await HLSRemoteRangeStreamer.stream(
                range: range, from: prefetched.sourceURL, fallbackURLs: alternateURLs, headers: headers,
                responseHeader: responseHeader, connection: connection,
                cacheLimit: cachePolicy.streamingCacheLimitBytes,
                startupChunkSize: startupChunkSize(for: request.path, transform: transform), transform: transform,
                closesConnection: closesConnection, transferSnapshot: transferSnapshot, environment: environment,
                transport: handoffTransport, initialLegStartedAt: prefetched.startedAt,
                onFirstByteReceived: onFirstByteReceived) { bytes in
                await HLSProxyStartupMetrics.shared.record(
                    metricsID: startupMetricsID, path: request.path, bytes: bytes,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: claimTime),
                    source: "startupStreamPrefetch")
            }
        }
        continueConnectionIfKeptAlive(
            result.keptConnectionAlive, connectionID: connectionID, connection: connection, trailingData: trailingData)
        #if DEBUG
            recoveryScope.event(recoveryTicket, "rangeComplete", source: "network", bytes: result.bytesReceived)
            let receivedBytesForDiagnostics: Int? = result.bytesReceived
        #else
            let receivedBytesForDiagnostics: Int? = nil
        #endif
        let claimElapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: claimTime)
        let upstreamElapsedMilliseconds = max((CACurrentMediaTime() - prefetched.startedAt) * 1_000, 1)
        let streamedBytes = result.cachePayload?.byteCount ?? Int(range.length)
        let selectedURL = result.finalSourceURL
        for stalledURL in result.stalledURLs.removingDuplicates() where stalledURL != selectedURL {
            await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                host: stalledURL.host, reason: "midstream-stall", metricsID: metricsID, networkClass: networkClass)
        }
        let shouldAvoidSlowStartupHost = Self.shouldSessionAvoidSlowStartupHost(
            path: request.path, elapsedMilliseconds: upstreamElapsedMilliseconds, bytes: streamedBytes,
            sourceURLCount: canonicalURLs.count, environment: environment)
        let allowsSpeedSample =
            result.resumedCount == 0 || result.finalLegBytes >= HLSMidStreamResumePolicy.minimumSpeedSampleBytes
        if allowsSpeedSample {
            await HLSSourcePreferenceCache.shared.recordResult(
                url: selectedURL, for: canonicalURLs, elapsedMilliseconds: upstreamElapsedMilliseconds,
                bytes: Int64(streamedBytes), succeeded: true, metricsID: metricsID, networkClass: networkClass)
        }
        if shouldAvoidSlowStartupHost {
            let reason = Self.slowStartupAvoidanceReason(
                path: request.path, elapsedMilliseconds: upstreamElapsedMilliseconds)
            await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                host: selectedURL.host, reason: reason, metricsID: metricsID, networkClass: networkClass)
        } else {
            await HLSSourcePreferenceCache.shared.recordPreferredURL(
                selectedURL, for: canonicalURLs, networkClass: networkClass)
        }
        await recordProxyRangeMetrics(
            path: request.path, cacheSource: "startupStreamPrefetch", startupSource: "startupStreamPrefetch",
            bytes: streamedBytes, elapsedMilliseconds: claimElapsedMilliseconds, traceSource: "startupStreamPrefetch",
            traceBytes: receivedBytesForDiagnostics, cdnHost: selectedURL.host)
        await persistUnreservedStreamCachePayload(
            result.cachePayload, url: selectedURL, primaryURL: primaryURL, range: range, path: request.path,
            isHedge: false, storagePolicy: cachePolicy.storagePolicy)
        await PlayerMetricsLog.record(
            .network, metricsID: metricsID ?? request.path,
            message:
                "startupStreamPrefetch host=\(selectedURL.host ?? "-") lead=\(Int(leadMilliseconds.rounded()))ms claimTotal=\(Int(claimElapsedMilliseconds.rounded()))ms upstream=\(Int(upstreamElapsedMilliseconds.rounded()))ms bytes=\(streamedBytes / 1024)KB resumes=\(result.resumedCount)"
        )
    }
    nonisolated private func streamRemoteByteRange(
        _ range: HTTPByteRange, from urls: [URL], primaryURL: URL, contentType: String,
        transform: HLSMediaSegmentTransform?, trackBitrateBps: Int = 0, request: HLSProxyRequest,
        headers: [String: String], totalLength: Int64, servedRange: HTTPByteRange?, connectionID: ObjectIdentifier,
        to connection: NWConnection, trailingData: Data = Data(), recoveryRequestID: String? = nil) async throws {
        #if DEBUG
            let recoveryTicket = recoveryScope.ticket(for: recoveryRequestID)
        #endif
        let canonicalURLs = urls.removingDuplicates()
        let environment = PlaybackEnvironment.current
        let networkClass = environment.networkClass
        let transferSnapshot = playbackTransferSnapshot()
        let isAudio = request.path.contains("/media/audio/")
        var sourceURLs = await HLSSourcePreferenceCache.shared.preferredURLs(
            for: canonicalURLs, networkClass: networkClass)
        let parallelPlan: HLSParallelChunkPlan? =
            !isAudio
            ? HLSParallelChunkPolicy.plan(
                range: range, sourceURLCount: sourceURLs.count, trackBitrateBps: trackBitrateBps,
                paceState: HLSTransferPaceMeter.shared.snapshot(), snapshot: transferSnapshot,
                environment: environment, isAudio: false)
            : nil
        if let parallelPlan {
            if request.path.contains("/segment-0.m4s") {
                startupStreamingPrefetchSlot.cancelIfUnclaimed()
            }
            #if DEBUG
                RecoveryRangeTaskContext.current?.record(
                    "rangeTaskUnreserved",
                    fields: ["transport": "parallelRange", "pieces": String(parallelPlan.pieces.count)])
            #endif
            try await streamParallelRange(
                range, plan: parallelPlan, canonicalURLs: canonicalURLs, sourceURLs: sourceURLs,
                environment: environment, transferSnapshot: transferSnapshot, primaryURL: primaryURL,
                contentType: contentType, transform: transform, request: request, headers: headers,
                totalLength: totalLength, servedRange: servedRange, connectionID: connectionID, to: connection,
                trailingData: trailingData, recoveryRequestID: recoveryRequestID)
            return
        }
        if !isAudio, request.path.contains("/segment-0.m4s"),
            let prefetched = startupStreamingPrefetchSlot.claim(range: range, canonicalURLs: canonicalURLs)
        {
            #if DEBUG
                RecoveryRangeTaskContext.current?.record(
                    "rangeTaskUnreserved", fields: ["transport": "startupStreamPrefetch"])
            #endif
            do {
                try await streamPrefetchedStartupRange(
                    prefetched, range: range, canonicalURLs: canonicalURLs, sourceURLs: sourceURLs,
                    environment: environment, transferSnapshot: transferSnapshot, primaryURL: primaryURL,
                    contentType: contentType, transform: transform, request: request, headers: headers,
                    totalLength: totalLength, servedRange: servedRange, connectionID: connectionID, to: connection,
                    trailingData: trailingData, recoveryRequestID: recoveryRequestID)
                return
            } catch {
                if error is HLSRangeStreamError || Task.isCancelled {
                    throw error
                }
                let failedElapsedMs = max((CACurrentMediaTime() - prefetched.startedAt) * 1_000, 0)
                await HLSSourcePreferenceCache.shared.recordFailure(
                    url: prefetched.sourceURL, for: canonicalURLs, elapsedMilliseconds: failedElapsedMs,
                    error: error, metricsID: metricsID, networkClass: networkClass)
                PlayerMetricsLog.logger.info(
                    "hlsProxyStartupStreamingPrefetchFallback path=\(request.path, privacy: .public) host=\(prefetched.sourceURL.host ?? "-", privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
                let alternateCandidates = sourceURLs.filter { $0 != prefetched.sourceURL }
                if !alternateCandidates.isEmpty {
                    sourceURLs = alternateCandidates + [prefetched.sourceURL]
                }
            }
        }
        let shouldHedge = Self.shouldHedgeStartupRange(
            path: request.path, sourceURLCount: canonicalURLs.count, environment: environment,
            startupMediaHedgeActive: isStartupMediaHedgeActive)
            || (Self.isMediaSegmentPath(request.path)
                && HLSTransferPaceMeter.shared.shouldTriggerSteadyStateHedge(
                    snapshot: transferSnapshot, sourceURLCount: canonicalURLs.count, environment: environment,
                    isAudio: isAudio))
        if shouldHedge {
            #if DEBUG
                RecoveryRangeTaskContext.current?.record(
                    "rangeTaskUnreserved", fields: ["transport": "hedgedStreaming"])
            #endif
            try await streamHedgedStartupRange(
                range, canonicalURLs: canonicalURLs, sourceURLs: sourceURLs, environment: environment,
                primaryURL: primaryURL, contentType: contentType, transform: transform, request: request,
                headers: headers, totalLength: totalLength, servedRange: servedRange, connectionID: connectionID,
                to: connection, trailingData: trailingData, recoveryRequestID: recoveryRequestID)
            return }
        let cachePolicy = Self.segmentCachePolicy(for: request.path)
        var lastError: Error?
        for (index, url) in sourceURLs.enumerated() {
            try Task.checkCancellation()
            let reservation = await VideoRangeCache.shared.reserveExternalFetch(
                url: url, range: range, maxCacheBytes: cachePolicy.streamingCacheLimitBytes)
            switch reservation {
            case .cached(let data):
                #if DEBUG
                    recoveryScope.event(recoveryTicket, "rangeFirstByte", source: "cache", bytes: data.count)
                    recoveryScope.event(recoveryTicket, "rangeComplete", source: "cache", bytes: data.count)
                #endif
                let cachedStart = CACurrentMediaTime()
                let responseData = transform?.apply(to: data) ?? data
                enqueueSendData(responseData, contentType: contentType, request: request, totalLength: totalLength,
                    servedRange: servedRange, connectionID: connectionID, to: connection, trailingData: trailingData)
                PlayerMetricsLog.logger.info(
                    "hlsProxyRangeStreamCacheHit path=\(request.path, privacy: .public) bytes=\(responseData.count, privacy: .public)"
                )
                await recordProxyRangeMetrics(
                    path: request.path, cacheSource: "streamCache", startupSource: "streamCache",
                    bytes: responseData.count,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: cachedStart),
                    traceSource: "mediaCache", includesTraceElapsed: false)
                return case .pending(let task):
                do {
                    let joinedStart = CACurrentMediaTime()
                    #if DEBUG
                        recoveryScope.event(recoveryTicket, "rangeSource", source: "joined")
                    #endif
                    let data = try await task.value
                    #if DEBUG
                        recoveryScope.event(recoveryTicket, "rangeComplete", source: "joined", bytes: data.count)
                    #endif
                    let responseData = transform?.apply(to: data) ?? data
                    enqueueSendData(responseData, contentType: contentType, request: request, totalLength: totalLength,
                        servedRange: servedRange, connectionID: connectionID, to: connection,
                            trailingData: trailingData)
                    PlayerMetricsLog.logger.info(
                        "hlsProxyRangeStreamJoined path=\(request.path, privacy: .public) bytes=\(responseData.count, privacy: .public)"
                    )
                    await recordProxyRangeMetrics(
                        path: request.path, cacheSource: "streamJoin", startupSource: "streamJoin",
                        bytes: responseData.count,
                        elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: joinedStart),
                        traceSource: "joined", includesTraceElapsed: false)
                    return } catch {
                    lastError = error
                    guard index < sourceURLs.count - 1, !Task.isCancelled else { break }
                    continue
                }
            case .unreserved, .reserved: break
            }
            do {
                let streamStart = CACurrentMediaTime()
                let closesConnection = request.shouldCloseConnection || transform != nil
                let responseHeader = streamingHeaderData(
                    contentType: contentType, request: request, responseLength: range.length, totalLength: totalLength,
                    servedRange: servedRange, closesConnection: closesConnection)
                let startupMetricsID = metricsID
                #if DEBUG
                    let onFirstByteReceived = makeStreamingFirstByteHandler(
                        traceSource: "network", path: request.path, startupMetricsID: startupMetricsID,
                        recoveryTicket: recoveryTicket)
                #else
                    let onFirstByteReceived: (@Sendable (URL, Int, Double, CFTimeInterval) -> Void)? = nil
                #endif
                let midStreamFallbackURLs =
                    Array(sourceURLs.dropFirst(index + 1)) + Array(sourceURLs.prefix(index))
                let streamResult = try await HLSRemoteRangeStreamer.stream(
                    range: range, from: url, fallbackURLs: midStreamFallbackURLs, headers: headers,
                    responseHeader: responseHeader, connection: connection,
                    cacheLimit: cachePolicy.streamingCacheLimitBytes,
                    startupChunkSize: startupChunkSize(for: request.path, transform: transform), transform: transform,
                    closesConnection: closesConnection, transferSnapshot: transferSnapshot, environment: environment,
                    onFirstByteReceived: onFirstByteReceived) { bytes in
                    await HLSProxyStartupMetrics.shared.record(
                        metricsID: startupMetricsID, path: request.path, bytes: bytes,
                        elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: streamStart), source: "stream")
                }
                continueConnectionIfKeptAlive(
                    streamResult.keptConnectionAlive, connectionID: connectionID, connection: connection,
                    trailingData: trailingData)
                let streamElapsed = PlayerMetricsLog.elapsedMilliseconds(since: streamStart)
                let cacheData = streamResult.cachePayload
                let streamedBytes = streamResult.cachePayload?.byteCount ?? Int(range.length)
                let resolvedURL = streamResult.finalSourceURL
                #if DEBUG
                    let receivedBytesForDiagnostics: Int? = streamResult.bytesReceived
                    recoveryScope.event(
                        recoveryTicket, "rangeComplete", source: "network", bytes: streamResult.bytesReceived)
                #else
                    let receivedBytesForDiagnostics: Int? = nil
                #endif
                for stalledURL in streamResult.stalledURLs.removingDuplicates() where stalledURL != resolvedURL {
                    await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                        host: stalledURL.host, reason: "midstream-resume", metricsID: metricsID,
                        networkClass: networkClass)
                }
                if streamResult.resumedCount > 0 {
                    await PlayerMetricsLog.record(
                        .network, metricsID: metricsID ?? request.path,
                        message:
                            "midStreamResume resumes=\(streamResult.resumedCount) from=\(url.host ?? "-") to=\(resolvedURL.host ?? "-") bytes=\(streamedBytes / 1024)KB total=\(Int(streamElapsed.rounded()))ms"
                    )
                }
                let shouldAvoidSlowStartupHost = Self.shouldSessionAvoidSlowStartupHost(
                    path: request.path, elapsedMilliseconds: streamElapsed, bytes: streamedBytes,
                    sourceURLCount: canonicalURLs.count, environment: environment)
                let allowsSpeedSample =
                    streamResult.resumedCount == 0
                    || streamResult.finalLegBytes >= HLSMidStreamResumePolicy.minimumSpeedSampleBytes
                if allowsSpeedSample {
                    await HLSSourcePreferenceCache.shared.recordResult(
                        url: resolvedURL, for: canonicalURLs, elapsedMilliseconds: streamElapsed,
                        bytes: Int64(streamedBytes), succeeded: true, metricsID: metricsID, networkClass: networkClass)
                }
                if shouldAvoidSlowStartupHost {
                    let reason = Self.slowStartupAvoidanceReason(path: request.path, elapsedMilliseconds: streamElapsed)
                    await HLSSourcePreferenceCache.shared.recordSessionAvoidance(
                        host: resolvedURL.host, reason: reason, metricsID: metricsID, networkClass: networkClass)
                    await PlayerMetricsLog.record(.network, metricsID: metricsID ?? request.path,
                        message: "startupAvoid host=\(resolvedURL.host ?? "-") reason=\(reason) bytes=\(streamedBytes / 1024)KB"
                    )
                }
                if request.path.contains("/segment-0.m4s") || request.path.contains("/init.mp4") {
                    await PlayerMetricsLog.record(.network, metricsID: metricsID ?? request.path,
                        message: "host=\(resolvedURL.host ?? "-") \(Int(streamElapsed.rounded()))ms \(streamedBytes / 1024)KB")
                }
                await recordProxyRangeMetrics(
                    path: request.path, cacheSource: "stream", startupSource: nil, bytes: streamedBytes,
                    elapsedMilliseconds: streamElapsed, traceSource: "network", traceBytes: receivedBytesForDiagnostics)
                if !shouldAvoidSlowStartupHost {
                    await HLSSourcePreferenceCache.shared.recordPreferredURL(
                        resolvedURL, for: canonicalURLs, networkClass: networkClass)
                }
                if case .reserved(let token) = reservation {
                    if let cacheData {
                        let extraURLs = Array(
                            Self.deduplicatedCacheLookupURLs([url, resolvedURL, primaryURL]).dropFirst())
                        switch cacheData {
                        case .data(let data):
                            await VideoRangeCache.shared.finishExternalFetch(
                                token, data: data, storagePolicy: cachePolicy.storagePolicy)
                            for extraURL in extraURLs {
                                await VideoRangeCache.shared.store(
                                    data, url: extraURL, range: range, storagePolicy: cachePolicy.storagePolicy)
                            }
                        case .file(let tempURL):
                            if cachePolicy.storagePolicy == .memoryAndDisk {
                                let adopted = await VideoRangeCache.shared.finishExternalFetch(
                                    token, adoptingTempFile: tempURL, additionalURLs: extraURLs)
                                if !adopted {
                                    PlayerMetricsLog.logger.error(
                                        "hlsProxyRangeStreamCacheWriteFailed path=\(request.path, privacy: .public) error=adoptTempFileFailed"
                                    )
                                }
                            } else {
                                cacheData.cleanup()
                                await VideoRangeCache.shared.failExternalFetch(
                                    token, error: HLSRangeStreamError.notCacheable)
                            }
                        }
                    } else {
                        await VideoRangeCache.shared.failExternalFetch(token, error: HLSRangeStreamError.notCacheable)
                    }
                } else {
                    await persistUnreservedStreamCachePayload(
                        cacheData, url: resolvedURL, primaryURL: primaryURL, range: range, path: request.path,
                        isHedge: false, storagePolicy: cachePolicy.storagePolicy)
                }
                if index > 0 {
                    PlayerMetricsLog.logger.info(
                        "hlsProxyRangeStreamFallbackSuccess fallbackIndex=\(index, privacy: .public) path=\(request.path, privacy: .public)"
                    )
                }
                return } catch {
                if case .reserved(let token) = reservation {
                    await VideoRangeCache.shared.failExternalFetch(token, error: error)
                }
                await HLSSourcePreferenceCache.shared.recordFailure(
                    url: url, for: canonicalURLs, elapsedMilliseconds: 0, error: error, metricsID: metricsID,
                    networkClass: networkClass)
                lastError = error
                if let streamError = error as? HLSRangeStreamError, !streamError.isRetryable { break }
                guard index < sourceURLs.count - 1, !Task.isCancelled else { break }
                PlayerMetricsLog.logger.info(
                    "hlsProxyRangeStreamFallbackSwitch fallbackIndex=\(index + 1, privacy: .public) path=\(request.path, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
        }
        throw lastError ?? PlayerEngineError.unsupportedMedia
    }
    nonisolated private func streamingHeaderData(
        contentType: String, request: HLSProxyRequest, responseLength: Int64, totalLength: Int64,
        servedRange: HTTPByteRange?, closesConnection: Bool = true) -> Data {
        HLSProxyHTTPResponseBuilder.dataResponse(
            contentType: contentType, request: request, responseLength: responseLength, totalLength: totalLength,
            servedRange: servedRange, closesConnection: closesConnection).headerData
    }
    nonisolated private func sendData(
        _ data: Data, contentType: String, request: HLSProxyRequest, totalLength: Int64? = nil,
        servedRange: HTTPByteRange? = nil, to connection: NWConnection, closesConnection: Bool = true,
        trailingData: Data = Data()) {
        let body = request.method == "HEAD" ? Data() : data
        let response = HLSProxyHTTPResponseBuilder.dataResponse(
            contentType: contentType, request: request, responseLength: Int64(data.count), totalLength: totalLength,
            servedRange: servedRange, closesConnection: closesConnection)
        sendResponse(statusLine: response.statusLine, headers: response.headers, body: body, to: connection,
            closesConnection: closesConnection, trailingData: trailingData)
    }
    nonisolated private func sendError(_ statusCode: Int, reason: String, to connection: NWConnection) {
        let errorResponse = HLSProxyHTTPResponseBuilder.errorResponse(statusCode: statusCode, reason: reason)
        sendResponse(statusLine: errorResponse.response.statusLine, headers: errorResponse.response.headers,
            body: errorResponse.body, to: connection)
    }
    nonisolated private func sendResponse(
        statusLine: String, headers: [String: String], body: Data, to connection: NWConnection,
        closesConnection: Bool = true, trailingData: Data = Data()) {
        var response = HLSProxyHTTPResponse(statusLine: statusLine, headers: headers).headerData
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { [weak self] error in
                guard error == nil, !closesConnection, let self else {
                    connection.cancel()
                    return }
                self.continueReceiving(from: connection, bufferedData: trailingData)
            })
    }
    nonisolated private func isConnectionActive(_ identifier: ObjectIdentifier) -> Bool {
        !isSessionClosed && hub.isConnectionActive(identifier)
    }
}
