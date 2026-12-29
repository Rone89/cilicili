import Compression
import CryptoKit
import Foundation
import Network
import OSLog
import os

nonisolated enum LiveDanmakuDiagnosticPhase: Equatable, Sendable {
    case idle, fetchingConfig, connecting, authenticating, waitingForPackets, receiving, rendering, reconnecting
    case stopped, failed
    private var meta: (title: String, icon: String) {
        switch self {
        case .idle: ("待启动", "pause.circle")
        case .fetchingConfig: ("取配置", "arrow.down.circle")
        case .connecting: ("连接中", "network")
        case .authenticating: ("鉴权中", "key.horizontal")
        case .waitingForPackets: ("等收包", "clock")
        case .receiving: ("接收中", "waveform.path.ecg")
        case .rendering: ("已渲染", "checkmark.circle.fill")
        case .reconnecting: ("重连中", "arrow.clockwise")
        case .stopped: ("已停止", "stop.circle")
        case .failed: ("异常", "exclamationmark.triangle.fill")
        }
    }
    var title: String { meta.title }
    var systemImage: String { meta.icon }
}

nonisolated enum LiveDanmakuDiagnosticEvent: Sendable {
    case serviceStarted(roomID: Int)
    case historyLoaded(count: Int)
    case historyFailed(error: String)
    case configRequestStarted, configLoaded, webSocketResumed, authSent, heartbeatStarted, messageReceived, authReply
    case endpointAttempt(index: Int, total: Int, endpoint: String)
    case endpointFailed(endpoint: String, error: String)
    case danmakuParsed
    case danmakuParsedBatch(count: Int)
    case itemsDelivered(count: Int)
    case reconnectScheduled(error: String)
    case stopped
    case renderState(isDanmakuEnabled: Bool, overlayItemCount: Int, hasPresentedPlayback: Bool)
}

nonisolated struct LiveDanmakuDiagnosticSnapshot: Equatable, Sendable {
    var roomID: Int
    var phase: LiveDanmakuDiagnosticPhase = .idle
    var historyMessageCount: Int?
    var historyError, lastEndpointError, lastError: String?
    var endpointAttemptCount = 0, endpointFailureCount = 0, danmakuCommandCount = 0, deliveredItemCount = 0
    init(roomID: Int) { self.roomID = roomID }
    var historySummary: String {
        if let historyMessageCount { return "\(historyMessageCount) 条" }
        return historyError != nil ? "加载失败" : "加载中"
    }
    var endpointSummary: String { "\(endpointAttemptCount) 尝试 · \(endpointFailureCount) 失败" }
    mutating func apply(_ event: LiveDanmakuDiagnosticEvent) {
        switch event {
        case .serviceStarted(let roomID):
            self = LiveDanmakuDiagnosticSnapshot(roomID: roomID)
            phase = .fetchingConfig
        case .historyLoaded(let count):
            historyMessageCount = max(0, count)
            historyError = nil
        case .historyFailed(let error):
            historyMessageCount = nil
            historyError = error
        case .configRequestStarted:
            phase = .fetchingConfig
            lastError = nil
        case .configLoaded:
            phase = .connecting
            lastError = nil
        case .endpointAttempt:
            endpointAttemptCount += 1
            phase = .connecting
        case .endpointFailed(let endpoint, let error):
            endpointFailureCount += 1
            lastEndpointError = "\(URL(string: endpoint)?.host ?? endpoint)：\(error)"
        case .webSocketResumed, .authSent: phase = .authenticating
        case .heartbeatStarted: phase = .waitingForPackets
        case .messageReceived: if phase != .rendering { phase = .receiving }
        case .authReply: if phase != .rendering { phase = .waitingForPackets }
        case .danmakuParsed: danmakuCommandCount += 1
        case .danmakuParsedBatch(let count): danmakuCommandCount += max(0, count)
        case .itemsDelivered(let count):
            deliveredItemCount += count
            phase = .rendering
        case .reconnectScheduled(let error):
            lastError = error
            phase = .reconnecting
        case .stopped: phase = .stopped
        case .renderState: break
        }
    }
}

// MARK: - WebSocket Transports

private nonisolated protocol LiveDanmakuTransport: AnyObject, Sendable {
    var requiresExplicitHandshake: Bool { get }
    var failureLogLabel: String { get }
    func open() async throws
    func send(_ data: Data) async throws
    func receive() async throws -> Data
    func cancel()
    func terminalFailure() async -> String?
}

private enum LiveDanmakuWebSocketOpenError: LocalizedError, Sendable {
    case failed(String)
    var errorDescription: String? {
        if case .failed(let reason) = self { return reason }
        return nil
    }
}

private actor LiveDanmakuNetworkWebSocketOpenGate {
    private var isReady = false
    private var terminalFailure: String?
    private var isCancelled = false
    private var continuation: CheckedContinuation<Void, Error>?
    func waitForReady() async throws {
        if isCancelled { throw CancellationError() }
        if let terminalFailure { throw LiveDanmakuWebSocketOpenError.failed(terminalFailure) }
        if isReady { return }
        try await withCheckedThrowingContinuation { self.continuation = $0 }
    }
    func ready() {
        guard !isCancelled, terminalFailure == nil else { return }
        isReady = true
        continuation?.resume()
        continuation = nil
    }
    func failed(_ reason: String) {
        guard !isCancelled else { return }
        terminalFailure = reason
        continuation?.resume(throwing: LiveDanmakuWebSocketOpenError.failed(reason))
        continuation = nil
    }
    func cancel() {
        isCancelled = true
        continuation?.resume(throwing: CancellationError())
        continuation = nil
    }
    func failureReason() -> String? { terminalFailure }
}

private nonisolated final class LiveDanmakuURLSessionTransport: LiveDanmakuTransport, @unchecked Sendable {
    let task: URLSessionWebSocketTask
    init(_ task: URLSessionWebSocketTask) { self.task = task }
    var requiresExplicitHandshake: Bool { false }
    var failureLogLabel: String { "liveDanmaku endpoint failed" }
    func open() async throws { task.resume() }
    func send(_ data: Data) async throws { try await task.send(.data(data)) }
    func receive() async throws -> Data {
        while true {
            switch try await task.receive() {
            case .data(let value): return value
            case .string(let value): return Data(value.utf8)
            @unknown default: continue
            }
        }
    }
    func cancel() { task.cancel(with: .goingAway, reason: nil) }
    func terminalFailure() async -> String? { nil }
}

private nonisolated final class LiveDanmakuNetworkWebSocket: LiveDanmakuTransport, @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "cc.bili.live-danmaku.network-websocket")
    private let openGate = LiveDanmakuNetworkWebSocketOpenGate()
    var requiresExplicitHandshake: Bool { true }
    var failureLogLabel: String { "liveDanmaku network endpoint failed" }
    init(endpoint: URL, headers: [String: String]) {
        let wsOptions = NWProtocolWebSocket.Options()
        wsOptions.autoReplyPing = true
        wsOptions.maximumMessageSize = 2 * 1024 * 1024
        wsOptions.setAdditionalHeaders(headers.filter { !$0.value.isEmpty }.map { (name: $0.key, value: $0.value) })
        let parameters = NWParameters(tls: NWProtocolTLS.Options(), tcp: NWProtocolTCP.Options())
        parameters.defaultProtocolStack.applicationProtocols.insert(wsOptions, at: 0)
        let connection = NWConnection(to: .url(endpoint), using: parameters)
        self.connection = connection
        connection.stateUpdateHandler = { [openGate] state in
            switch state {
            case .ready: Task { await openGate.ready() }
            case .failed(let error): Task { await openGate.failed(error.localizedDescription) }
            case .cancelled: Task { await openGate.failed("系统网络连接已取消") }
            default: break
            }
        }
    }
    deinit { connection.cancel() }
    func open() async throws {
        connection.start(queue: queue)
        try await withTaskCancellationHandler {
            try await openGate.waitForReady()
        } onCancel: { [connection, openGate] in
            connection.cancel()
            Task { await openGate.cancel() }
        }
    }
    func send(_ data: Data) async throws {
        let context = NWConnection.ContentContext(
            identifier: "bili-live-binary", metadata: [NWProtocolWebSocket.Metadata(opcode: .binary)])
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(
                content: data, contentContext: context, isComplete: true,
                completion: .contentProcessed { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                })
        }
    }
    func receive() async throws -> Data {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                connection.receiveMessage { data, _, _, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else { continuation.resume(throwing: LiveDanmakuWebSocketOpenError.failed("系统网络连接未返回可读取的数据")) }
                }
            }
        } onCancel: { [connection] in
            connection.cancel()
        }
    }
    func cancel() {
        connection.cancel()
        Task { [openGate] in await openGate.cancel() }
    }
    func terminalFailure() async -> String? { await openGate.failureReason() }
}

private enum LiveDanmakuRawWebSocketError: LocalizedError, Sendable {
    case handshakeRejected(status: String, detail: String)
    case invalidHandshake(detail: String)
    case protocolViolation(String)
    case closed(code: Int?, reason: String?)
    case transportClosed
    var errorDescription: String? {
        switch self {
        case .handshakeRejected(let status, let detail): return "原始握手被服务端拒绝（\(status)）：\(detail)"
        case .invalidHandshake(let detail): return "原始握手响应无效：\(detail)"
        case .protocolViolation(let detail): return "原始 WebSocket 协议异常：\(detail)"
        case .closed(let code, let reason):
            return "服务端关闭 WebSocket（code \(code.map(String.init) ?? "未提供")）：\(reason?.emptyToNil ?? "未提供原因")"
        case .transportClosed: return "原始 WebSocket 传输已关闭"
        }
    }
}

struct LiveDanmakuRawWebSocketFrame: Sendable {
    let isFinal: Bool
    let opcode: UInt8
    let payload: Data
}

private enum LiveDanmakuRawWebSocketMessageEvent: Sendable {
    case data(Data)
    case ping(Data)
    case closed(code: Int?, reason: String?)
    case ignore
}

actor LiveDanmakuRawWebSocketReceiveBuffer {
    private static let crlfCRLF = Data([13, 10, 13, 10])
    private var buffer = Data()
    private var readOffset = 0
    func append(_ data: Data) {
        if readOffset >= buffer.count {
            buffer.removeAll(keepingCapacity: true)
            readOffset = 0
        }
        buffer.append(data)
    }
    func takeHandshakeResponse() -> Data? {
        let searchStart = buffer.startIndex + readOffset
        guard searchStart < buffer.endIndex,
            let range = buffer.range(of: Self.crlfCRLF, in: searchStart..<buffer.endIndex)
        else { return nil }
        let response = Data(buffer[searchStart..<range.upperBound])
        readOffset = range.upperBound - buffer.startIndex
        compactIfNeeded()
        return response
    }
    func takeFrame() -> LiveDanmakuRawWebSocketFrame? {
        let available = buffer.count - readOffset
        guard available >= 2 else { return nil }
        let headerInfo: (
            isFinal: Bool, opcode: UInt8, payloadOffset: Int, payloadLength: Int,
            maskKey: (UInt8, UInt8, UInt8, UInt8)?
        )? = buffer.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            let base = readOffset
            let b0 = bytes[base]
            let b1 = bytes[base + 1]
            let isFinal = (b0 & 0x80) != 0
            let opcode = b0 & 0x0F
            let isMasked = (b1 & 0x80) != 0
            let lengthMarker = Int(b1 & 0x7F)
            var offset = 2
            let payloadLength: Int
            switch lengthMarker {
            case 0...125:
                payloadLength = lengthMarker
            case 126:
                guard available >= offset + 2 else { return nil }
                payloadLength = (Int(bytes[base + offset]) << 8) | Int(bytes[base + offset + 1])
                offset += 2
            case 127:
                guard available >= offset + 8 else { return nil }
                var value: UInt64 = 0
                for i in 0..<8 { value = (value << 8) | UInt64(bytes[base + offset + i]) }
                guard value <= UInt64(Int.max) else { return nil }
                payloadLength = Int(value)
                offset += 8
            default:
                return nil
            }
            let maskKey: (UInt8, UInt8, UInt8, UInt8)?
            if isMasked {
                guard available >= offset + 4 else { return nil }
                maskKey = (
                    bytes[base + offset], bytes[base + offset + 1],
                    bytes[base + offset + 2], bytes[base + offset + 3]
                )
                offset += 4
            } else {
                maskKey = nil
            }
            guard payloadLength <= 2 * 1024 * 1024, available >= offset + payloadLength else { return nil }
            return (isFinal, opcode, offset, payloadLength, maskKey)
        }
        guard let info = headerInfo else { return nil }
        let payloadStart = buffer.startIndex + readOffset + info.payloadOffset
        let payloadEnd = payloadStart + info.payloadLength
        var payload = Data(buffer[payloadStart..<payloadEnd])
        if let mask = info.maskKey, !payload.isEmpty {
            payload.withUnsafeMutableBytes { rawBuffer in
                let dst = rawBuffer.bindMemory(to: UInt8.self)
                let m0 = mask.0, m1 = mask.1, m2 = mask.2, m3 = mask.3
                let count = dst.count
                var i = 0
                while i + 4 <= count {
                    dst[i] ^= m0
                    dst[i + 1] ^= m1
                    dst[i + 2] ^= m2
                    dst[i + 3] ^= m3
                    i += 4
                }
                while i < count {
                    switch i & 3 {
                    case 0: dst[i] ^= m0
                    case 1: dst[i] ^= m1
                    case 2: dst[i] ^= m2
                    default: dst[i] ^= m3
                    }
                    i += 1
                }
            }
        }
        readOffset += info.payloadOffset + info.payloadLength
        compactIfNeeded()
        return LiveDanmakuRawWebSocketFrame(isFinal: info.isFinal, opcode: info.opcode, payload: payload)
    }
    private func compactIfNeeded() {
        if readOffset >= buffer.count {
            buffer.removeAll(keepingCapacity: true)
            readOffset = 0
        } else if readOffset >= 8_192 && readOffset * 2 >= buffer.count {
            buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + readOffset))
            readOffset = 0
        }
    }
}

private actor LiveDanmakuRawWebSocketMessageAccumulator {
    private var fragmentedOpcode: UInt8?
    private var fragmentedPayload = Data()
    func process(_ frame: LiveDanmakuRawWebSocketFrame) -> LiveDanmakuRawWebSocketMessageEvent {
        switch frame.opcode {
        case 0x8:
            guard frame.payload.count >= 2 else { return .closed(code: nil, reason: nil) }
            let closeCode = frame.payload.withUnsafeBytes { rawBuffer -> Int in
                let bytes = rawBuffer.bindMemory(to: UInt8.self)
                return (Int(bytes[0]) << 8) | Int(bytes[1])
            }
            let reason = frame.payload.count > 2 ? String(data: frame.payload.dropFirst(2), encoding: .utf8) : nil
            return .closed(code: closeCode, reason: reason)
        case 0x9: return .ping(frame.payload)
        case 0x0:
            guard fragmentedOpcode != nil else { return .ignore }
            fragmentedPayload.append(frame.payload)
            guard frame.isFinal else { return .ignore }
            let completed = fragmentedPayload
            fragmentedOpcode = nil
            fragmentedPayload.removeAll(keepingCapacity: true)
            return .data(completed)
        case 0x1, 0x2:
            guard fragmentedOpcode == nil else { return .ignore }
            guard !frame.isFinal else { return .data(frame.payload) }
            fragmentedOpcode = frame.opcode
            fragmentedPayload = frame.payload
            return .ignore
        default: return .ignore
        }
    }
}

nonisolated final class LiveDanmakuRawWebSocket: LiveDanmakuTransport, @unchecked Sendable {
    private let endpoint: URL
    private let headers: [String: String]
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "cc.bili.live-danmaku.raw-websocket")
    private let openGate = LiveDanmakuNetworkWebSocketOpenGate()
    private let receiveBuffer = LiveDanmakuRawWebSocketReceiveBuffer()
    private let messageAccumulator = LiveDanmakuRawWebSocketMessageAccumulator()
    fileprivate var requiresExplicitHandshake: Bool { true }
    fileprivate var failureLogLabel: String { "liveDanmaku raw endpoint failed" }
    init(endpoint: URL, headers: [String: String]) {
        self.endpoint = endpoint
        self.headers = headers
        let host = endpoint.host ?? "broadcastlv.chat.bilibili.com"
        let port = NWEndpoint.Port(rawValue: UInt16(clamping: endpoint.port ?? 443)) ?? .https
        let tlsOptions = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tlsOptions.securityProtocolOptions, host)
        let parameters = NWParameters(tls: tlsOptions, tcp: NWProtocolTCP.Options())
        self.connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters)
        connection.stateUpdateHandler = { [openGate] state in
            switch state {
            case .ready: Task { await openGate.ready() }
            case .failed(let error): Task { await openGate.failed(error.localizedDescription) }
            case .cancelled: Task { await openGate.failed("原始 WebSocket 连接已取消") }
            default: break
            }
        }
    }
    deinit { connection.cancel() }
    func open() async throws {
        connection.start(queue: queue)
        try await withTaskCancellationHandler {
            try await openGate.waitForReady()
            let key = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) }).base64EncodedString()
            try await sendRaw(Self.rawUpgradeRequest(endpoint: endpoint, headers: headers, key: key))
            while true {
                if let response = await receiveBuffer.takeHandshakeResponse() {
                    try Self.validateHandshakeResponse(response, expectedKey: key)
                    return
                }
                await receiveBuffer.append(try await receiveChunk())
            }
        } onCancel: { [connection, openGate] in
            connection.cancel()
            Task { await openGate.cancel() }
        }
    }
    func send(_ data: Data) async throws { try await sendFrame(opcode: 0x2, payload: data) }
    func receive() async throws -> Data {
        while true {
            if let frame = await receiveBuffer.takeFrame() {
                switch await messageAccumulator.process(frame) {
                case .data(let data): return data
                case .ping(let payload): try await sendFrame(opcode: 0xA, payload: payload)
                case .closed(let code, let reason):
                    throw LiveDanmakuRawWebSocketError.closed(code: code, reason: reason)
                case .ignore: break
                }
                continue
            }
            await receiveBuffer.append(try await receiveChunk())
        }
    }
    func cancel() {
        connection.cancel()
        Task { [openGate] in await openGate.cancel() }
    }
    func terminalFailure() async -> String? { await openGate.failureReason() }
    private func sendRaw(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(
                content: data,
                completion: .contentProcessed { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                })
        }
    }
    private func receiveChunk() async throws -> Data {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
                    content, _, isComplete, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let content, !content.isEmpty {
                        continuation.resume(returning: content)
                    } else if isComplete {
                        continuation.resume(throwing: LiveDanmakuRawWebSocketError.transportClosed)
                    } else {
                        continuation.resume(throwing: LiveDanmakuRawWebSocketError.protocolViolation("传输层返回空数据"))
                    }
                }
            }
        } onCancel: { [connection] in
            connection.cancel()
        }
    }
    private func sendFrame(opcode: UInt8, payload: Data) async throws {
        guard payload.count <= 2 * 1024 * 1024 else { throw LiveDanmakuRawWebSocketError.protocolViolation("待发送帧过大") }
        let mask = (0..<4).map { _ in UInt8.random(in: .min ... .max) }
        var frame = Data([0x80 | (opcode & 0x0F)])
        switch payload.count {
        case 0...125: frame.append(0x80 | UInt8(payload.count))
        case 126...Int(UInt16.max):
            frame.append(0x80 | 126)
            frame.appendBE(UInt16(payload.count))
        default:
            frame.append(0x80 | 127)
            frame.appendBE(UInt64(payload.count))
        }
        frame.append(contentsOf: mask)
        frame.append(contentsOf: payload.enumerated().map { $1 ^ mask[$0 % 4] })
        try await sendRaw(frame)
    }
    static func rawUpgradeRequest(endpoint: URL, headers: [String: String], key: String) -> Data {
        let host = endpoint.host ?? "broadcastlv.chat.bilibili.com"
        let authority = (endpoint.port != nil && endpoint.port != 443) ? "\(host):\(endpoint.port!)" : host
        let path = endpoint.path.isEmpty ? "/sub" : endpoint.path
        let query = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)?.percentEncodedQuery
        let target = (query?.isEmpty == false) ? "\(path)?\(query!)" : path
        let reserved: Set<String> = ["host", "connection", "upgrade", "sec-websocket-key", "sec-websocket-version"]
        var lines = ["GET \(target) HTTP/1.1", "Host: \(authority)", "Upgrade: websocket", "Connection: Upgrade",
            "Sec-WebSocket-Key: \(key)", "Sec-WebSocket-Version: 13"]
        for (name, value) in headers.sorted(by: { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending })
        where !reserved.contains(name.lowercased()) {
            let cleanName = name.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
            let cleanVal = value.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
            if !cleanName.isEmpty, !cleanVal.isEmpty { lines.append("\(cleanName): \(cleanVal)") }
        }
        lines.append("")
        lines.append("")
        return Data(lines.joined(separator: "\r\n").utf8)
    }
    static func validateHandshakeResponse(_ response: Data, expectedKey: String) throws {
        guard let text = String(data: response, encoding: .utf8) else {
            throw LiveDanmakuRawWebSocketError.invalidHandshake(detail: "响应不是 UTF-8 文本")
        }
        let lines = text.components(separatedBy: "\r\n")
        guard let statusLine = lines.first else {
            throw LiveDanmakuRawWebSocketError.invalidHandshake(detail: "缺少 HTTP 状态行")
        }
        var headerValues = [String: String]()
        for line in lines.dropFirst() {
            guard let separator = line.firstIndex(of: ":") else { continue }
            let name = line[..<separator].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, headerValues[name] == nil { headerValues[name] = value }
        }
        guard statusLine.contains(" 101 ") || statusLine.hasSuffix(" 101") else {
            let detail = lines.dropFirst().first(where: { !$0.isEmpty }) ?? "未提供详情"
            throw LiveDanmakuRawWebSocketError.handshakeRejected(status: statusLine, detail: detail)
        }
        guard headerValues["upgrade"]?.lowercased() == "websocket" else {
            throw LiveDanmakuRawWebSocketError.invalidHandshake(detail: "缺少 Upgrade: websocket")
        }
        let expectedAccept = Data(
            Insecure.SHA1.hash(data: Data("\(expectedKey)258EAFA5-E914-47DA-95CA-C5AB0DC85B11".utf8))
        ).base64EncodedString()
        guard headerValues["sec-websocket-accept"] == expectedAccept else {
            throw LiveDanmakuRawWebSocketError.invalidHandshake(detail: "Sec-WebSocket-Accept 校验失败")
        }
    }
}

// MARK: - LiveDanmakuService

nonisolated final class LiveDanmakuService: @unchecked Sendable {
    typealias ItemHandler = @MainActor ([DanmakuItem]) -> Void
    typealias DiagnosticHandler = @MainActor (LiveDanmakuDiagnosticEvent) -> Void
    typealias DiagnosticBatchHandler = @MainActor ([LiveDanmakuDiagnosticEvent]) -> Void
    private enum Operation {
        static let heartbeat = 2
        static let heartbeatReply = 3
        static let command = 5
        static let auth = 7
        static let authReply = 8
    }
    private struct Packet {
        let version, operation: Int
        let body: Data
    }
    private enum ConnectionError: LocalizedError, Sendable {
        case noEndpoint, webSocketOpenTimedOut, authenticationTimedOut
        case authenticationConnectionFailed(String)
        case authenticationRejected(code: Int)
        case endpointsExhausted(attempts: Int, lastEndpoint: String, lastError: String)
        var errorDescription: String? {
            switch self {
            case .noEndpoint: "直播弹幕服务没有返回可用节点"
            case .webSocketOpenTimedOut: "弹幕节点未在限定时间内完成 WebSocket 握手"
            case .authenticationTimedOut: "弹幕节点未在限定时间内返回鉴权结果"
            case .authenticationConnectionFailed(let reason): "鉴权回包前连接已断开：\(reason)"
            case .authenticationRejected(let code): "弹幕节点拒绝鉴权（code \(code)）"
            case .endpointsExhausted(let attempts, let lastEndpoint, let lastError):
                "已尝试 \(attempts) 次弹幕连接；最后 \(lastEndpoint)：\(lastError)"
            }
        }
    }
    private enum WebSocketConnectionMode: Sendable {
        case direct, browserCompatible, networkFramework, rawHandshake
        var label: String {
            switch self {
            case .direct: "标准连接"
            case .browserCompatible: "兼容连接"
            case .networkFramework: "系统网络连接"
            case .rawHandshake: "原始握手兜底"
            }
        }
    }
    private enum EndpointFailureStage: Sendable, Equatable {
        case handshake, authSend, authReply, receiving
        var label: String {
            switch self {
            case .handshake: "握手前"
            case .authSend: "握手后发送鉴权"
            case .authReply: "鉴权回包前"
            case .receiving: "鉴权完成后收包"
            }
        }
    }
    private struct EndpointConnectionFailure: LocalizedError, Sendable {
        let endpoint: URL
        let mode: WebSocketConnectionMode
        let stage: EndpointFailureStage
        let reason: String
        var errorDescription: String? { "\(mode.label) · \(stage.label)：\(reason)" }
    }
    enum AuthenticationReply: Equatable {
        case accepted
        case rejected(code: Int)
    }
    private struct ParseResult {
        var items: [DanmakuItem] = []
        var danmakuParsedCount = 0
        var sawAuthReply = false
        mutating func append(_ other: ParseResult) {
            if !other.items.isEmpty { items.append(contentsOf: other.items) }
            danmakuParsedCount += other.danmakuParsedCount
            if other.sawAuthReply { sawAuthReply = true }
        }
    }
    private struct LiveMessagePayload {
        let text: String
        let color: UInt32
        let mode: Int
        let fontSize: Double
        var senderName: String? = nil
        var inlineEmotes: [String: BiliInlineEmote] = [:]
    }
    private let roomID: Int
    private let api: BiliAPIClient
    private let session: URLSession
    private let onItems: ItemHandler
    private let onDiagnosticBatch: DiagnosticBatchHandler?
    private let logger = Logger(subsystem: "cc.bili", category: "LiveDanmaku")
    private let stateQueue = DispatchQueue(label: "cc.bili.live-danmaku.state")
    private let verboseDiagnosticsLock = OSAllocatedUnfairLock(initialState: false)
    private let reportedPhaseLock = OSAllocatedUnfairLock<LiveDanmakuDiagnosticPhase>(initialState: .idle)
    private var activeTransport: (any LiveDanmakuTransport)?
    private var heartbeatTask, receiveTask, reconnectTask: Task<Void, Never>?
    private var isStopped = false
    private var reconnectAttempt = 0
    private let startDate = Date()
    private static let authenticationTimeoutNanoseconds: UInt64 = 5_000_000_000
    init(
        roomID: Int, api: BiliAPIClient, onDiagnostics: DiagnosticHandler? = nil,
        onDiagnosticBatch: DiagnosticBatchHandler? = nil, onItems: @escaping ItemHandler
    ) {
        self.roomID = roomID
        self.api = api
        if let onDiagnosticBatch {
            self.onDiagnosticBatch = onDiagnosticBatch
        } else if let onDiagnostics {
            self.onDiagnosticBatch = { events in
                for event in events { onDiagnostics(event) }
            }
        } else {
            self.onDiagnosticBatch = nil
        }
        self.onItems = onItems
        self.session = URLSession(configuration: .default)
    }
    deinit {
        // The final reference may be released by a stateQueue callback.
        stopWithExclusiveAccess()
        session.invalidateAndCancel()
    }
    func setVerboseDiagnosticsEnabled(_ enabled: Bool) {
        verboseDiagnosticsLock.withLock { $0 = enabled }
    }
    func start() {
        stateQueue.async { [weak self] in
            guard let self, self.activeTransport == nil, !self.isStopped else { return }
            self.emitDiagnostic(.serviceStarted(roomID: self.roomID))
            self.connect()
        }
    }
    func stop() {
        stateQueue.sync { stopWithExclusiveAccess() }
    }
    private func stopWithExclusiveAccess() {
        guard !isStopped else { return }
        isStopped = true
        heartbeatTask?.cancel()
        receiveTask?.cancel()
        reconnectTask?.cancel()
        heartbeatTask = nil
        receiveTask = nil
        reconnectTask = nil
        reconnectAttempt = 0
        activeTransport?.cancel()
        activeTransport = nil
        emitDiagnostic(.stopped)
    }
    private func connect() {
        receiveTask?.cancel()
        heartbeatTask?.cancel()
        receiveTask = Task { [weak self] in
            guard let self else { return }
            do {
                let context = await api.liveDanmakuClientContext(roomID: roomID)
                emitDiagnostic(.configRequestStarted)
                let info = try await api.fetchLiveDanmakuConnectionInfo(
                    roomID: roomID, cookieHeader: context.cookieHeader, transportSession: session)
                let fallback = URL(string: "wss://broadcastlv.chat.bilibili.com:443/sub")
                var seen = Set<URL>()
                let endpoints = (info.hostList.compactMap(\.webSocketURL) + [fallback].compactMap { $0 }).filter {
                    seen.insert($0).inserted
                }
                guard !endpoints.isEmpty else { throw ConnectionError.noEndpoint }
                logger.notice(
                    "liveDanmaku config room=\(self.roomID, privacy: .public) uid=\(context.uid, privacy: .public) cookie=\(!context.cookieHeader.isEmpty, privacy: .public) tokenLength=\(info.token?.count ?? 0, privacy: .public) endpoints=\(endpoints.count, privacy: .public)"
                )
                emitDiagnostic(.configLoaded)
                try await connectToEndpointCandidates(
                    endpoints, token: info.token, uid: context.uid, compatibilityHeaders: context.headers)
            } catch {
                emitDiagnostic(.reconnectScheduled(error: error.localizedDescription))
                logger.warning(
                    "liveDanmaku reconnect room=\(self.roomID, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
                await scheduleReconnectIfNeeded()
            }
        }
    }
    private func emitDiagnostic(_ event: LiveDanmakuDiagnosticEvent) {
        reportedPhaseLock.withLock { phase in
            phase = Self.nextDiagnosticPhase(after: event, current: phase)
        }
        guard let onDiagnosticBatch else { return }
        Task { @MainActor in onDiagnosticBatch([event]) }
    }
    private static func nextDiagnosticPhase(
        after event: LiveDanmakuDiagnosticEvent, current: LiveDanmakuDiagnosticPhase
    ) -> LiveDanmakuDiagnosticPhase {
        switch event {
        case .serviceStarted, .configRequestStarted: return .fetchingConfig
        case .configLoaded, .endpointAttempt: return .connecting
        case .webSocketResumed, .authSent: return .authenticating
        case .heartbeatStarted: return .waitingForPackets
        case .messageReceived: return current == .rendering ? .rendering : .receiving
        case .authReply: return current == .rendering ? .rendering : .waitingForPackets
        case .itemsDelivered: return .rendering
        case .reconnectScheduled: return .reconnecting
        case .stopped: return .stopped
        case .historyLoaded, .historyFailed, .endpointFailed, .danmakuParsed, .danmakuParsedBatch, .renderState:
            return current
        }
    }
    static func shouldEmitFrameDiagnostics(
        currentPhase: LiveDanmakuDiagnosticPhase,
        sawAuthReply: Bool,
        hasItems: Bool,
        isVerboseDiagnosticsEnabled: Bool
    ) -> (shouldEmit: Bool, nextPhase: LiveDanmakuDiagnosticPhase) {
        var nextPhase = currentPhase == .rendering ? .rendering : LiveDanmakuDiagnosticPhase.receiving
        if sawAuthReply, nextPhase != .rendering {
            nextPhase = .waitingForPackets
        }
        if hasItems {
            nextPhase = .rendering
        }
        let phaseChanged = nextPhase != currentPhase
        return (shouldEmit: isVerboseDiagnosticsEnabled || phaseChanged, nextPhase: nextPhase)
    }
    private func setActiveTransport(_ transport: any LiveDanmakuTransport) async -> Bool {
        await withCheckedContinuation { continuation in
            stateQueue.async { [weak self] in
                guard let self, !self.isStopped else {
                    transport.cancel()
                    continuation.resume(returning: false)
                    return
                }
                self.activeTransport?.cancel()
                self.activeTransport = transport
                continuation.resume(returning: true)
            }
        }
    }
    private func isCurrentTransport(_ transport: any LiveDanmakuTransport) async -> Bool {
        await withCheckedContinuation { continuation in
            stateQueue.async { [weak self] in
                guard let self, !self.isStopped else {
                    continuation.resume(returning: false)
                    return
                }
                continuation.resume(returning: self.activeTransport === transport)
            }
        }
    }
    private func clearCurrentTransport(_ transport: any LiveDanmakuTransport) async {
        await withCheckedContinuation { continuation in
            stateQueue.async { [weak self] in
                if let self, self.activeTransport === transport {
                    self.activeTransport = nil
                    self.heartbeatTask?.cancel()
                    self.heartbeatTask = nil
                }
                continuation.resume()
            }
        }
    }
    private func makeTransport(endpoint: URL, mode: WebSocketConnectionMode, headers: [String: String])
        -> any LiveDanmakuTransport {
        switch mode {
        case .direct: return LiveDanmakuURLSessionTransport(session.webSocketTask(with: endpoint))
        case .browserCompatible:
            return LiveDanmakuURLSessionTransport(
                session.webSocketTask(with: Self.browserCompatibleWebSocketRequest(endpoint: endpoint,
                    headers: headers))
            )
        case .networkFramework: return LiveDanmakuNetworkWebSocket(endpoint: endpoint, headers: headers)
        case .rawHandshake: return LiveDanmakuRawWebSocket(endpoint: endpoint, headers: headers)
        }
    }
    private func connectToEndpointCandidates(_ endpoints: [URL], token: String?, uid: Int,
        compatibilityHeaders: [String: String]) async throws {
        let passes: [(mode: WebSocketConnectionMode, headers: [String: String])] = [
            (.browserCompatible, compatibilityHeaders), (.direct, [:]), (.networkFramework, compatibilityHeaders),
            (.rawHandshake, compatibilityHeaders)]
        var allFailures = [EndpointConnectionFailure]()
        for (passIndex, pass) in passes.enumerated() {
            let failures = try await connectPass(
                endpoints, token: token, uid: uid, mode: pass.mode, headers: pass.headers,
                attemptOffset: allFailures.count, totalAttemptCount: endpoints.count * passes.count)
            if failures.isEmpty { return }
            allFailures.append(contentsOf: failures)
            let canContinue = passIndex < passes.count - 1
                && failures.allSatisfy { $0.stage == .handshake || $0.stage == .authSend || $0.stage == .authReply }
            guard canContinue else { break }
        }
        guard let last = allFailures.last else { throw ConnectionError.noEndpoint }
        throw ConnectionError.endpointsExhausted(
            attempts: allFailures.count, lastEndpoint: last.endpoint.host ?? last.endpoint.absoluteString,
            lastError: last.errorDescription ?? last.reason)
    }
    private func connectPass(_ endpoints: [URL], token: String?, uid: Int, mode: WebSocketConnectionMode,
        headers: [String: String], attemptOffset: Int, totalAttemptCount: Int
    ) async throws -> [EndpointConnectionFailure] {
        var failures = [EndpointConnectionFailure]()
        for (index, endpoint) in endpoints.enumerated() {
            guard !Task.isCancelled else { throw CancellationError() }
            let transport = makeTransport(endpoint: endpoint, mode: mode, headers: headers)
            guard await setActiveTransport(transport) else { throw CancellationError() }
            emitDiagnostic(
                .endpointAttempt(
                    index: attemptOffset + index + 1, total: totalAttemptCount, endpoint: endpoint.absoluteString))
            if transport.requiresExplicitHandshake {
                do {
                    try await waitForTransportOpen(transport)
                    emitDiagnostic(.webSocketResumed)
                } catch is CancellationError {
                    transport.cancel()
                    throw CancellationError()
                } catch {
                    failures.append(
                        await endpointFailure(
                            endpoint: endpoint, transport: transport, mode: mode, stage: .handshake, error: error))
                    continue
                }
            } else {
                try? await transport.open()
                emitDiagnostic(.webSocketResumed)
            }
            do {
                let body = try Self.authenticationBody(roomID: roomID, uid: uid, token: token)
                try await transport.send(Self.encodePacket(operation: Operation.auth, body: body))
                emitDiagnostic(.authSent)
            } catch is CancellationError {
                transport.cancel()
                throw CancellationError()
            } catch {
                failures.append(
                    await endpointFailure(
                        endpoint: endpoint, transport: transport, mode: mode, stage: .authSend, error: error))
                continue
            }
            do {
                try await receiveLoop(transport, awaitsAuthentication: true)
                return []
            } catch is CancellationError {
                transport.cancel()
                throw CancellationError()
            } catch {
                let stage: EndpointFailureStage =
                    if case .authenticationConnectionFailed = error as? ConnectionError { .authReply } else {
                        .receiving
                    }
                failures.append(
                    await endpointFailure(
                        endpoint: endpoint, transport: transport, mode: mode, stage: stage, error: error))
            }
        }
        return failures
    }
    private func endpointFailure(endpoint: URL, transport: any LiveDanmakuTransport, mode: WebSocketConnectionMode,
        stage: EndpointFailureStage, error: Error) async -> EndpointConnectionFailure {
        let terminal: String?
        if transport.requiresExplicitHandshake {
            await Task.yield()
            terminal = await transport.terminalFailure()
        } else { terminal = nil }
        let reason = terminal ?? error.localizedDescription
        let failure = EndpointConnectionFailure(endpoint: endpoint, mode: mode, stage: stage, reason: reason)
        let desc = failure.errorDescription ?? reason
        emitDiagnostic(.endpointFailed(endpoint: endpoint.absoluteString, error: desc))
        transport.cancel()
        await clearCurrentTransport(transport)
        logger.notice(
            "\(transport.failureLogLabel, privacy: .public) room=\(self.roomID, privacy: .public) host=\(endpoint.host ?? endpoint.absoluteString, privacy: .public) error=\(desc, privacy: .public)"
        )
        return failure
    }
    private func waitForTransportOpen(_ transport: any LiveDanmakuTransport) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await transport.open() }
            group.addTask {
                try await Task.sleep(nanoseconds: Self.authenticationTimeoutNanoseconds)
                transport.cancel()
                throw ConnectionError.webSocketOpenTimedOut
            }
            guard try await group.next() != nil else { throw ConnectionError.webSocketOpenTimedOut }
            group.cancelAll()
        }
    }
    private static let heartbeatPacketData = encodePacket(operation: Operation.heartbeat, body: Data())
    private func startHeartbeat(on transport: any LiveDanmakuTransport) {
        stateQueue.async { [weak self] in
            guard let self, !self.isStopped, self.activeTransport === transport else { return }
            self.heartbeatTask?.cancel()
            self.emitDiagnostic(.heartbeatStarted)
            self.heartbeatTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(30), tolerance: .seconds(2))
                    guard !Task.isCancelled, let self, await self.isCurrentTransport(transport) else { return }
                    do {
                        try await transport.send(Self.heartbeatPacketData)
                    } catch {
                        guard !Task.isCancelled else { return }
                        self.emitDiagnostic(.reconnectScheduled(error: error.localizedDescription))
                    }
                }
            }
        }
    }
    private func receiveLoop(_ transport: any LiveDanmakuTransport, awaitsAuthentication: Bool) async throws {
        var awaitsAuthentication = awaitsAuthentication
        var hasResetReconnectAttempt = false
        while !Task.isCancelled {
            let data: Data
            do {
                data = try await receiveMessage(on: transport, authenticationTimeout: awaitsAuthentication)
            } catch is CancellationError { throw CancellationError() } catch {
                if awaitsAuthentication {
                    throw ConnectionError.authenticationConnectionFailed(error.localizedDescription)
                }
                throw error
            }
            if awaitsAuthentication, let authenticationReply = Self.authenticationReply(in: data) {
                switch authenticationReply {
                case .accepted:
                    awaitsAuthentication = false
                    if !hasResetReconnectAttempt {
                        hasResetReconnectAttempt = true
                        stateQueue.async { [weak self] in self?.reconnectAttempt = 0 }
                    }
                    startHeartbeat(on: transport)
                case .rejected(let code): throw ConnectionError.authenticationRejected(code: code)
                }
            } else if !awaitsAuthentication && !hasResetReconnectAttempt {
                hasResetReconnectAttempt = true
                stateQueue.async { [weak self] in self?.reconnectAttempt = 0 }
            }
            let result = Self.parseItems(from: data, roomID: roomID, startDate: startDate)
            let items = result.items
            let isVerboseDiagnostics = verboseDiagnosticsLock.withLock { $0 }
            let shouldEmitDiagnostics: Bool
            if onDiagnosticBatch != nil {
                shouldEmitDiagnostics = reportedPhaseLock.withLock { phase in
                    let decision = Self.shouldEmitFrameDiagnostics(
                        currentPhase: phase,
                        sawAuthReply: result.sawAuthReply,
                        hasItems: !items.isEmpty,
                        isVerboseDiagnosticsEnabled: isVerboseDiagnostics)
                    phase = decision.nextPhase
                    return decision.shouldEmit
                }
            } else {
                shouldEmitDiagnostics = false
            }
            if shouldEmitDiagnostics || !items.isEmpty {
                let batchEvents = shouldEmitDiagnostics ? Self.makeFrameDiagnosticEvents(for: result) : []
                let diagBatch = shouldEmitDiagnostics ? onDiagnosticBatch : nil
                let itemsHandler = onItems
                await MainActor.run {
                    if let diagBatch, !batchEvents.isEmpty { diagBatch(batchEvents) }
                    if !items.isEmpty { itemsHandler(items) }
                }
            }
        }
    }
    private static func makeFrameDiagnosticEvents(for result: ParseResult) -> [LiveDanmakuDiagnosticEvent] {
        var events: [LiveDanmakuDiagnosticEvent] = [.messageReceived]
        events.reserveCapacity(4)
        if result.sawAuthReply { events.append(.authReply) }
        if result.danmakuParsedCount > 0 { events.append(.danmakuParsedBatch(count: result.danmakuParsedCount)) }
        if !result.items.isEmpty { events.append(.itemsDelivered(count: result.items.count)) }
        return events
    }
    private func receiveMessage(on transport: any LiveDanmakuTransport, authenticationTimeout: Bool) async throws
        -> Data {
        guard authenticationTimeout else { return try await transport.receive() }
        return try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask { try await transport.receive() }
            group.addTask {
                try await Task.sleep(nanoseconds: Self.authenticationTimeoutNanoseconds)
                transport.cancel()
                throw ConnectionError.authenticationTimedOut
            }
            guard let message = try await group.next() else { throw ConnectionError.authenticationTimedOut }
            group.cancelAll()
            return message
        }
    }
    private func scheduleReconnectIfNeeded() async {
        await withCheckedContinuation { continuation in
            stateQueue.async { [weak self] in
                guard let self, !self.isStopped else {
                    continuation.resume()
                    return
                }
                self.activeTransport?.cancel()
                self.activeTransport = nil
                self.heartbeatTask?.cancel()
                self.heartbeatTask = nil
                self.reconnectTask?.cancel()
                let delays: [UInt64] = [2_000_000_000, 4_000_000_000, 8_000_000_000, 15_000_000_000, 30_000_000_000,
                    45_000_000_000]
                let delayNanoseconds = delays[min(max(self.reconnectAttempt, 0), delays.count - 1)]
                self.reconnectAttempt = min(self.reconnectAttempt + 1, 5)
                self.reconnectTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: delayNanoseconds)
                    guard !Task.isCancelled else { return }
                    self?.stateQueue.async { [weak self] in
                        guard let self, !self.isStopped, self.activeTransport == nil else { return }
                        self.connect()
                    }
                }
                continuation.resume()
            }
        }
    }
    static func browserCompatibleWebSocketRequest(endpoint: URL, headers: [String: String]) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 30
        for (key, value) in headers where !value.isEmpty { request.setValue(value, forHTTPHeaderField: key) }
        return request
    }
    private struct AuthenticationRequestBody: Encodable {
        let roomid: Int
        let uid: Int
        let protover: Int
        let platform: String
        let type: Int
        let key: String
    }
    private struct AuthenticationReplyPayload: Decodable {
        let code: Int?
        enum CodingKeys: String, CodingKey { case code }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            code = c.lossyInt(.code)
        }
    }
    static func authenticationBody(roomID: Int, uid: Int, token: String?) throws -> Data {
        try JSONEncoder().encode(
            AuthenticationRequestBody(
                roomid: roomID, uid: uid, protover: 3, platform: "web", type: 2, key: token ?? ""))
    }
    static func authenticationReply(in data: Data) -> AuthenticationReply? {
        var reply: AuthenticationReply?
        forEachPacket(in: data) { packet in
            guard reply == nil, packet.operation == Operation.authReply else { return }
            guard let payload = try? JSONDecoder.bili.decode(AuthenticationReplyPayload.self, from: packet.body) else {
                reply = .rejected(code: -1)
                return
            }
            let code = payload.code ?? -1
            reply = code == 0 ? .accepted : .rejected(code: code)
        }
        return reply
    }
    private static func encodePacket(operation: Int, body: Data) -> Data {
        var data = Data()
        data.appendBE(UInt32(16 + body.count))
        data.appendBE(UInt16(16))
        data.appendBE(UInt16(1))
        data.appendBE(UInt32(operation))
        data.appendBE(UInt32(1))
        data.append(body)
        return data
    }
    private static func parseItems(from data: Data, roomID: Int, startDate: Date) -> ParseResult {
        var result = ParseResult()
        forEachPacket(in: data) { packet in
            if packet.operation == Operation.command {
                result.append(parseCommandPacket(packet, roomID: roomID, startDate: startDate))
            } else if packet.operation == Operation.authReply { result.sawAuthReply = true }
        }
        return result
    }
    static func parseWebSocketFrame(
        _ data: Data, roomID: Int, startDate: Date
    ) -> (items: [DanmakuItem], danmakuParsedCount: Int, sawAuthReply: Bool) {
        let parsed = parseItems(from: data, roomID: roomID, startDate: startDate)
        return (parsed.items, parsed.danmakuParsedCount, parsed.sawAuthReply)
    }
    static func encodePacketForTesting(operation: Int, version: Int = 1, body: Data) -> Data {
        var data = Data()
        data.appendBE(UInt32(16 + body.count))
        data.appendBE(UInt16(16))
        data.appendBE(UInt16(version))
        data.appendBE(UInt32(operation))
        data.appendBE(UInt32(1))
        data.append(body)
        return data
    }
    private static func parseCommandPacket(_ packet: Packet, roomID: Int, startDate: Date) -> ParseResult {
        switch packet.version {
        case 0, 1: return parseJSONCommands(packet.body, roomID: roomID, startDate: startDate)
        case 2, 3:
            let inflated = packet.version == 3
                ? (inflate(packet.body, algorithm: COMPRESSION_BROTLI) ?? inflate(packet.body,
                    algorithm: COMPRESSION_ZLIB))
                : inflate(packet.body, algorithm: COMPRESSION_ZLIB)
            guard let inflated else { return ParseResult() }
            var nested = parseItems(from: inflated, roomID: roomID, startDate: startDate)
            if nested.items.isEmpty, Self.looksLikeJSONContainer(inflated) {
                nested.append(parseJSONCommands(inflated, roomID: roomID, startDate: startDate))
            }
            return nested
        default: return ParseResult()
        }
    }
    private static func forEachPacket(in data: Data, _ body: (Packet) -> Void) {
        let totalCount = data.count
        guard totalCount >= 16 else { return }
        let baseIndex = data.startIndex
        data.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            var offset = 0
            while offset + 16 <= totalCount {
                let packetLength = Int(readBE32(bytes, at: offset))
                let headerLength = Int(readBE16(bytes, at: offset + 4))
                let version = Int(readBE16(bytes, at: offset + 6))
                let operation = Int(readBE32(bytes, at: offset + 8))
                guard packetLength >= headerLength, headerLength >= 16, offset + packetLength <= totalCount else { break }
                let bodyStart = baseIndex + offset + headerLength
                let bodyEnd = baseIndex + offset + packetLength
                body(Packet(version: version, operation: operation, body: data[bodyStart..<bodyEnd]))
                offset += packetLength
            }
        }
    }
    private static func readBE16(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> UInt16 {
        (UInt16(bytes[index]) << 8) | UInt16(bytes[index + 1])
    }
    private static func readBE32(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> UInt32 {
        (UInt32(bytes[index]) << 24) | (UInt32(bytes[index + 1]) << 16)
            | (UInt32(bytes[index + 2]) << 8) | UInt32(bytes[index + 3])
    }
    private struct AnyCodingKey: CodingKey {
        let stringValue: String
        let intValue: Int?
        init(_ stringValue: String) {
            self.stringValue = stringValue
            self.intValue = Int(stringValue)
        }
        init?(stringValue: String) { self.init(stringValue) }
        init?(intValue: Int) {
            self.stringValue = String(intValue)
            self.intValue = intValue
        }
    }
    private struct IgnoredJSONValue: Decodable {
        init(from decoder: Decoder) throws {}
    }
    private struct LossyDecodableElement<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }
    private struct InlineOrEmbeddedObject<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer(), let json = try? single.decode(String.self) {
                value = LiveDanmakuService.decodeEmbeddedObject(T.self, from: json)
            } else {
                value = try? T(from: decoder)
            }
        }
    }
    private struct LiveCommandFrame: Decodable {
        let commands: [LiveCommandEnvelope]
        init(from decoder: Decoder) throws {
            if var array = try? decoder.unkeyedContainer() {
                var parsed = [LiveCommandEnvelope]()
                if let count = array.count { parsed.reserveCapacity(count) }
                while !array.isAtEnd {
                    if let command = (try? array.decode(LossyDecodableElement<LiveCommandEnvelope>.self))?.value {
                        parsed.append(command)
                    }
                }
                commands = parsed
            } else if let command = try? LiveCommandEnvelope(from: decoder) {
                commands = [command]
            } else {
                commands = []
            }
        }
    }
    private struct LiveSenderPayload: Decodable {
        let name: String?
        private static let nameKeys = ["uname", "user_name", "username", "name"].map(AnyCodingKey.init)
        private static let nestedKeys = ["user", "user_info", "userInfo", "uinfo", "base", "data"].map(
            AnyCodingKey.init)
        init(from decoder: Decoder) throws {
            guard let c = try? decoder.container(keyedBy: AnyCodingKey.self) else {
                name = nil
                return
            }
            if let direct = LiveDanmakuService.firstNormalizedString(in: c, keys: Self.nameKeys) {
                name = direct
                return
            }
            for key in Self.nestedKeys {
                if let nested = try? c.decodeIfPresent(LiveSenderPayload.self, forKey: key),
                    let nestedName = nested.name {
                    name = nestedName
                    return
                }
            }
            name = nil
        }
    }
    private struct RawEmotePayload: Decodable {
        let url: String?
        let token: String?
        let width: Double?
        let height: Double?
        enum CodingKeys: String, CodingKey {
            case url, gifURL = "gif_url", urlWebP = "url_webp", urlPNG = "url_png"
            case text, emoticonUnique = "emoticon_unique", emote, width, height
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            url = LiveDanmakuService.firstTrimmedString(in: c, keys: [.url, .gifURL, .urlWebP, .urlPNG])
            token = LiveDanmakuService.firstTrimmedString(in: c, keys: [.text, .emoticonUnique, .emote])
            width = c.lossyDouble(.width)
            height = c.lossyDouble(.height)
        }
        func inlineEmote(fallbackToken: String) -> BiliInlineEmote? {
            guard let url else { return nil }
            return BiliInlineEmote(
                token: token ?? fallbackToken, url: url.normalizedBiliURL(), width: width, height: height)
        }
    }
    private struct EmoteExtraPayload: Decodable {
        let emots: [(token: String, emote: RawEmotePayload)]
        enum CodingKeys: String, CodingKey { case emots }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let emotsContainer = try? c.nestedContainer(keyedBy: AnyCodingKey.self, forKey: .emots) {
                var parsed = [(token: String, emote: RawEmotePayload)]()
                for key in emotsContainer.allKeys {
                    if let emote = (try? emotsContainer.decode(
                        InlineOrEmbeddedObject<RawEmotePayload>.self, forKey: key))?.value {
                        parsed.append((token: key.stringValue, emote: emote))
                    }
                }
                emots = parsed
            } else {
                emots = []
            }
        }
    }
    private struct EmoteDescriptorPayload: Decodable {
        let extra: EmoteExtraPayload?
        let emots: [(token: String, emote: RawEmotePayload)]
        enum CodingKeys: String, CodingKey { case extra, emots }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            extra = (try? c.decodeIfPresent(InlineOrEmbeddedObject<EmoteExtraPayload>.self, forKey: .extra))?.value
            if let emotsContainer = try? c.nestedContainer(keyedBy: AnyCodingKey.self, forKey: .emots) {
                var parsed = [(token: String, emote: RawEmotePayload)]()
                for key in emotsContainer.allKeys {
                    if let emote = (try? emotsContainer.decode(
                        InlineOrEmbeddedObject<RawEmotePayload>.self, forKey: key))?.value {
                        parsed.append((token: key.stringValue, emote: emote))
                    }
                }
                emots = parsed
            } else {
                emots = []
            }
        }
        var resolvedEmots: [(token: String, emote: RawEmotePayload)] { extra?.emots ?? emots }
    }
    private struct DanmakuColorSlot: Decodable {
        let color: UInt32?
        init(from decoder: Decoder) throws {
            guard let single = try? decoder.singleValueContainer() else {
                color = nil
                return
            }
            if let v = try? single.decode(UInt32.self), v > 0 {
                color = v
            } else if let v = try? single.decode(Int.self), v > 0 {
                color = UInt32(v)
            } else {
                color = nil
            }
        }
    }
    private struct DanmakuMetadataSlot: Decodable {
        let color: UInt32
        let singleEmote: RawEmotePayload?
        let descriptor: EmoteDescriptorPayload?
        init(from decoder: Decoder) throws {
            guard var meta = try? decoder.unkeyedContainer() else {
                color = 0xFF_FF_FF
                singleEmote = nil
                descriptor = nil
                return
            }
            var resolvedColor: UInt32 = 0xFF_FF_FF
            var resolvedSingle: RawEmotePayload?
            var resolvedDescriptor: EmoteDescriptorPayload?
            var index = 0
            while !meta.isAtEnd && index <= 15 {
                switch index {
                case 3:
                    resolvedColor = (try? meta.decode(DanmakuColorSlot.self))?.color ?? 0xFF_FF_FF
                case 13:
                    resolvedSingle = (try? meta.decode(InlineOrEmbeddedObject<RawEmotePayload>.self))?.value
                case 15:
                    resolvedDescriptor = (try? meta.decode(InlineOrEmbeddedObject<EmoteDescriptorPayload>.self))?.value
                default:
                    _ = try? meta.decode(IgnoredJSONValue.self)
                }
                index += 1
            }
            color = resolvedColor
            singleEmote = resolvedSingle
            descriptor = resolvedDescriptor
        }
        func inlineEmotes(for text: String) -> [String: BiliInlineEmote] {
            var emotes = [String: BiliInlineEmote]()
            func insert(_ emote: BiliInlineEmote, token: String) {
                guard let trimmedToken = token.trimmedNil else { return }
                emotes[trimmedToken] = BiliInlineEmote(
                    token: trimmedToken, url: emote.url, width: emote.width, height: emote.height)
            }
            if let singleEmote, let emote = singleEmote.inlineEmote(fallbackToken: text) {
                insert(emote, token: text)
            }
            if let descriptor {
                for (token, rawEmote) in descriptor.resolvedEmots {
                    if let emote = rawEmote.inlineEmote(fallbackToken: token) { insert(emote, token: token) }
                }
            }
            return emotes
        }
    }
    private struct DanmakuTextSlot: Decodable {
        let text: String?
        init(from decoder: Decoder) throws {
            text = (try? decoder.singleValueContainer()).flatMap { try? $0.decode(String.self) }
        }
    }
    private struct DanmakuSenderSlot: Decodable {
        let name: String?
        init(from decoder: Decoder) throws {
            if var array = try? decoder.unkeyedContainer() {
                if !array.isAtEnd { _ = try? array.decode(IgnoredJSONValue.self) }
                if !array.isAtEnd {
                    name = (try? array.decode(DanmakuTextSlot.self))?.text?.trimmedNil
                } else {
                    name = nil
                }
            } else {
                name = (try? LiveSenderPayload(from: decoder))?.name
            }
        }
    }
    private struct SuperChatDataPayload: Decodable {
        let payload: LiveMessagePayload?
        enum CodingKeys: String, CodingKey {
            case message, messageJPN = "message_jpn", messageTrans = "message_trans", msg, content
            case backgroundBottomColor = "background_bottom_color", backgroundColor = "background_color"
            case messageColor = "message_color"
        }
        init(from decoder: Decoder) throws {
            guard let c = try? decoder.container(keyedBy: CodingKeys.self),
                let text = LiveDanmakuService.firstNormalizedString(
                    in: c, keys: [.message, .messageJPN, .messageTrans, .msg, .content])
            else {
                payload = nil
                return
            }
            let color = LiveDanmakuService.firstColor(
                in: c, keys: [.backgroundBottomColor, .backgroundColor, .messageColor], defaultColor: 0xFACC15)
            let sender = (try? LiveSenderPayload(from: decoder))?.name
            payload = LiveMessagePayload(text: text, color: color, mode: 5, fontSize: 25, senderName: sender)
        }
    }
    private struct DMInteractionDataPayload: Decodable {
        let payload: LiveMessagePayload?
        private struct NestedTextPayload: Decodable {
            let text: String?
            let sender: String?
            enum CodingKeys: String, CodingKey { case msg, message, content, text, desc }
            init(from decoder: Decoder) throws {
                guard let c = try? decoder.container(keyedBy: CodingKeys.self) else {
                    text = nil
                    sender = nil
                    return
                }
                text = LiveDanmakuService.firstNormalizedString(
                    in: c, keys: [.msg, .message, .content, .text, .desc])
                sender = (try? LiveSenderPayload(from: decoder))?.name
            }
        }
        enum CodingKeys: String, CodingKey { case data }
        init(from decoder: Decoder) throws {
            let outer = try? NestedTextPayload(from: decoder)
            let c = try? decoder.container(keyedBy: CodingKeys.self)
            let nested = try? c?.decodeIfPresent(NestedTextPayload.self, forKey: .data)
            guard let text = outer?.text ?? nested?.text else {
                payload = nil
                return
            }
            let sender = outer?.sender ?? nested?.sender
            payload = LiveMessagePayload(
                text: LiveDanmakuService.textWithoutLeadingSenderName(text, senderName: sender),
                color: 0x7DD3FC, mode: 1, fontSize: 24, senderName: sender)
        }
    }
    private struct InteractWordDataPayload: Decodable {
        let payload: LiveMessagePayload?
        enum CodingKeys: String, CodingKey { case msg, message, content, text, msgType = "msg_type" }
        init(from decoder: Decoder) throws {
            guard let c = try? decoder.container(keyedBy: CodingKeys.self) else {
                payload = nil
                return
            }
            let sender = (try? LiveSenderPayload(from: decoder))?.name
            if let text = LiveDanmakuService.firstNormalizedString(in: c, keys: [.msg, .message, .content, .text]) {
                payload = LiveMessagePayload(
                    text: LiveDanmakuService.textWithoutLeadingSenderName(text, senderName: sender),
                    color: 0xE5E7EB, mode: 1, fontSize: 24, senderName: sender)
                return
            }
            let action = [1: "进入直播间", 2: "关注了直播间", 3: "分享了直播间", 4: "特别关注进入直播间"][
                c.lossyInt(.msgType) ?? 0]
            guard let sender, let action else {
                payload = nil
                return
            }
            payload = LiveMessagePayload(text: action, color: 0xE5E7EB, mode: 1, fontSize: 24, senderName: sender)
        }
    }
    private struct EntryEffectDataPayload: Decodable {
        let payload: LiveMessagePayload?
        enum CodingKeys: String, CodingKey { case copyWriting = "copy_writing", msg, content, text }
        init(from decoder: Decoder) throws {
            guard let c = try? decoder.container(keyedBy: CodingKeys.self),
                var text = LiveDanmakuService.firstNormalizedString(
                    in: c, keys: [.copyWriting, .msg, .content, .text])
            else {
                payload = nil
                return
            }
            let sender = (try? LiveSenderPayload(from: decoder))?.name
            if sender != nil, text.contains("<%user_name%>") {
                text = text.replacingOccurrences(of: "<%user_name%>", with: "")
            }
            guard let normalizedText = LiveDanmakuService.normalizedMessageText(text) else {
                payload = nil
                return
            }
            payload = LiveMessagePayload(
                text: LiveDanmakuService.textWithoutLeadingSenderName(normalizedText, senderName: sender),
                color: 0xFDE68A, mode: 1, fontSize: 24, senderName: sender)
        }
    }
    private struct GiftDataPayload: Decodable {
        let payload: LiveMessagePayload?
        enum CodingKeys: String, CodingKey {
            case giftName, giftNameSnake = "gift_name", gift, action
            case num, totalNum = "total_num", comboNum = "combo_num"
        }
        init(from decoder: Decoder) throws {
            guard let c = try? decoder.container(keyedBy: CodingKeys.self),
                let sender = (try? LiveSenderPayload(from: decoder))?.name,
                let giftName = LiveDanmakuService.firstNormalizedString(
                    in: c, keys: [.giftName, .giftNameSnake, .gift])
            else {
                payload = nil
                return
            }
            let action = LiveDanmakuService.firstNormalizedString(in: c, keys: [.action]) ?? "送出"
            let count = max(1, c.lossyInt(.num) ?? c.lossyInt(.totalNum) ?? c.lossyInt(.comboNum) ?? 1)
            payload = LiveMessagePayload(
                text: "\(action) \(count > 1 ? "\(count) 个 " : "")\(giftName)", color: 0xF9A8D4, mode: 1,
                fontSize: 24, senderName: sender)
        }
    }
    private struct GuardBuyDataPayload: Decodable {
        let payload: LiveMessagePayload?
        enum CodingKeys: String, CodingKey { case guardLevel = "guard_level" }
        init(from decoder: Decoder) throws {
            guard let c = try? decoder.container(keyedBy: CodingKeys.self),
                let sender = (try? LiveSenderPayload(from: decoder))?.name
            else {
                payload = nil
                return
            }
            let guardName = [1: "总督", 2: "提督", 3: "舰长"][c.lossyInt(.guardLevel) ?? 0] ?? "大航海"
            payload = LiveMessagePayload(
                text: "开通了\(guardName)", color: 0xFCA5A5, mode: 5, fontSize: 24, senderName: sender)
        }
    }
    private struct LiveCommandEnvelope: Decodable {
        let command: String?
        let payload: LiveMessagePayload?
        enum CodingKeys: String, CodingKey {
            case cmd, data, info
            case msgCommon = "msg_common", msgSelf = "msg_self", message, msg, content
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            guard let command = c.soft(.cmd) as String? else {
                self.command = nil
                self.payload = nil
                return
            }
            self.command = command
            let baseCommand: Substring = command.firstIndex(of: ":").map { command[..<$0] } ?? command[...]
            switch baseCommand {
            case "DANMU_MSG":
                guard var info = try? c.nestedUnkeyedContainer(forKey: .info) else {
                    self.payload = nil
                    return
                }
                var metadata: DanmakuMetadataSlot?
                var rawText: String?
                var sender: String?
                var index = 0
                while !info.isAtEnd && index <= 2 {
                    switch index {
                    case 0: metadata = try? info.decode(DanmakuMetadataSlot.self)
                    case 1: rawText = (try? info.decode(DanmakuTextSlot.self))?.text
                    case 2: sender = (try? info.decode(DanmakuSenderSlot.self))?.name
                    default: break
                    }
                    index += 1
                }
                guard let rawText, let normalizedText = LiveDanmakuService.normalizedMessageText(rawText) else {
                    self.payload = nil
                    return
                }
                let resolvedSender = sender
                    ?? (try? c.decodeIfPresent(LiveSenderPayload.self, forKey: .data))?.name
                self.payload = LiveMessagePayload(
                    text: normalizedText, color: metadata?.color ?? 0xFF_FF_FF, mode: 1, fontSize: 25,
                    senderName: resolvedSender, inlineEmotes: metadata?.inlineEmotes(for: normalizedText) ?? [:])
            case "SUPER_CHAT_MESSAGE", "SUPER_CHAT_MESSAGE_JPN":
                self.payload = (try? c.decodeIfPresent(SuperChatDataPayload.self, forKey: .data))?.payload
            case "DM_INTERACTION":
                self.payload = (try? c.decodeIfPresent(DMInteractionDataPayload.self, forKey: .data))?.payload
            case "INTERACT_WORD":
                self.payload = (try? c.decodeIfPresent(InteractWordDataPayload.self, forKey: .data))?.payload
            case "ENTRY_EFFECT":
                self.payload = (try? c.decodeIfPresent(EntryEffectDataPayload.self, forKey: .data))?.payload
            case "NOTICE_MSG":
                self.payload = LiveDanmakuService.firstNormalizedString(
                    in: c, keys: [.msgCommon, .msgSelf, .message, .msg, .content]
                ).map { LiveMessagePayload(text: $0, color: 0xFDE68A, mode: 5, fontSize: 24) }
            case "SEND_GIFT", "COMBO_SEND":
                self.payload = (try? c.decodeIfPresent(GiftDataPayload.self, forKey: .data))?.payload
            case "GUARD_BUY":
                self.payload = (try? c.decodeIfPresent(GuardBuyDataPayload.self, forKey: .data))?.payload
            default:
                self.payload = nil
            }
        }
    }
    private static func parseJSONCommands(_ data: Data, roomID: Int, startDate: Date) -> ParseResult {
        guard let frame = try? JSONDecoder.bili.decode(LiveCommandFrame.self, from: data) else { return ParseResult() }
        return frame.commands.reduce(into: ParseResult()) {
            $0.append(parseCommandEnvelope($1, roomID: roomID, startDate: startDate))
        }
    }
    private nonisolated static let liveMessageSequence = OSAllocatedUnfairLock(initialState: UInt64(0))
    nonisolated static func sanitizeCommandIdentifier(_ command: String) -> String {
        if !command.isEmpty, command.utf8.allSatisfy({
            ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A)
                || $0 == 0x5F || $0 == 0x3A || $0 == 0x2D
        }) {
            return command
        }
        var result = String.UnicodeScalarView()
        result.reserveCapacity(command.unicodeScalars.count)
        for scalar in command.unicodeScalars {
            let v = scalar.value
            if (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
                || v == 0x5F || v == 0x3A || v == 0x2D
            {
                result.append(scalar)
            } else {
                result.append("-")
            }
        }
        return String(result)
    }
    private static func parseCommandEnvelope(
        _ envelope: LiveCommandEnvelope, roomID: Int, startDate: Date
    ) -> ParseResult {
        guard let command = envelope.command, let payload = envelope.payload,
            let trimmedText = payload.text.trimmedNil
        else { return ParseResult() }
        let currentTime = max(0, Date().timeIntervalSince(startDate))
        let commandID = sanitizeCommandIdentifier(command)
        let seq = liveMessageSequence.withLock { state -> UInt64 in
            state &+= 1
            return state
        }
        let id = "live-\(roomID)-\(Int(currentTime * 1000))-\(commandID)-\(seq)"
        return ParseResult(
            items: [
                DanmakuItem(
                    id: id, time: currentTime, mode: payload.mode, fontSize: payload.fontSize, color: payload.color,
                    text: trimmedText, senderName: payload.senderName, inlineEmotes: payload.inlineEmotes)
            ],
            danmakuParsedCount: 1, sawAuthReply: false)
    }
    static func parsedItems(from commandJSON: Data, roomID: Int, startDate: Date) -> [DanmakuItem] {
        parseJSONCommands(commandJSON, roomID: roomID, startDate: startDate).items
    }
    private static func looksLikeJSONContainer(_ data: Data) -> Bool {
        data.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            for byte in bytes {
                if byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D { continue }
                return byte == 0x7B || byte == 0x5B
            }
            return false
        }
    }
    private static func decodeEmbeddedObject<T: Decodable>(_ type: T.Type, from rawString: String) -> T? {
        guard rawString.utf8.count > 2 else { return nil }
        var startsWithObject = false
        for byte in rawString.utf8 {
            if byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D { continue }
            startsWithObject = (byte == 0x7B)
            break
        }
        guard startsWithObject, let data = rawString.data(using: .utf8) else { return nil }
        return try? JSONDecoder.bili.decode(T.self, from: data)
    }
    private static func firstTrimmedString<K: CodingKey>(in container: KeyedDecodingContainer<K>, keys: [K]) -> String? {
        for key in keys {
            if let value = (try? container.decodeIfPresent(String.self, forKey: key))?.trimmedNil { return value }
        }
        return nil
    }
    private static func firstNormalizedString<K: CodingKey>(in container: KeyedDecodingContainer<K>, keys: [K])
        -> String? {
        for key in keys {
            if let value = (try? container.decodeIfPresent(String.self, forKey: key))
                .flatMap(normalizedMessageText) {
                return value
            }
        }
        return nil
    }
    nonisolated static func normalizedMessageText(_ text: String) -> String? {
        let scalars = text.unicodeScalars
        guard !scalars.isEmpty else { return nil }
        var isAlreadyClean = true
        var previousWasSpace = false
        for (offset, scalar) in scalars.enumerated() {
            if scalar == "<" {
                isAlreadyClean = false
                break
            }
            if scalar.properties.isWhitespace {
                if offset == 0 || scalar != " " || previousWasSpace {
                    isAlreadyClean = false
                    break
                }
                previousWasSpace = true
            } else {
                previousWasSpace = false
            }
        }
        if isAlreadyClean && !previousWasSpace { return text }

        var output = String.UnicodeScalarView()
        output.reserveCapacity(scalars.count)
        var pendingSpace = false
        var idx = scalars.startIndex
        while idx < scalars.endIndex {
            let scalar = scalars[idx]
            if scalar == "<" {
                let afterOpen = scalars.index(after: idx)
                var probe = afterOpen
                while probe < scalars.endIndex && scalars[probe] != ">" {
                    probe = scalars.index(after: probe)
                }
                if probe > afterOpen && probe < scalars.endIndex && scalars[probe] == ">" {
                    idx = scalars.index(after: probe)
                    continue
                }
            }
            if scalar.properties.isWhitespace {
                if !output.isEmpty { pendingSpace = true }
            } else {
                if pendingSpace {
                    output.append(" ")
                    pendingSpace = false
                }
                output.append(scalar)
            }
            idx = scalars.index(after: idx)
        }
        return output.isEmpty ? nil : String(output)
    }
    private static func firstColor<K: CodingKey>(
        in container: KeyedDecodingContainer<K>, keys: [K], defaultColor: UInt32
    ) -> UInt32 {
        for key in keys {
            if let v = try? container.decodeIfPresent(UInt32.self, forKey: key), v > 0 { return v }
            if let v = try? container.decodeIfPresent(Int.self, forKey: key), v > 0 { return UInt32(v) }
            if let v = try? container.decodeIfPresent(Double.self, forKey: key), v.isFinite, v > 0,
                v <= Double(UInt32.max) {
                return UInt32(v)
            }
            if let v = try? container.decodeIfPresent(String.self, forKey: key) {
                let sanitized = v.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "0x", with: "", options: .caseInsensitive)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                if !sanitized.isEmpty, let parsed = UInt32(sanitized, radix: 16) { return parsed }
            }
        }
        return defaultColor
    }
    private static func textWithoutLeadingSenderName(_ text: String, senderName: String?) -> String {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let senderName, trimmedText.hasPrefix(senderName) else { return trimmedText }
        let suffix = trimmedText.dropFirst(senderName.count).trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ":：,，-")).trimmingCharacters(in: .whitespacesAndNewlines)
        return suffix.isEmpty ? trimmedText : suffix
    }
    private static func inflate(_ data: Data, algorithm: compression_algorithm) -> Data? {
        guard !data.isEmpty else { return nil }
        return data.withUnsafeBytes { sourceBuffer -> Data? in
            guard let sourcePointer = sourceBuffer.bindMemory(to: UInt8.self).baseAddress else { return nil }
            let chunkSize = 64 * 1024
            let destinationPointer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
            defer { destinationPointer.deallocate() }
            var stream = compression_stream(dst_ptr: destinationPointer, dst_size: chunkSize, src_ptr: sourcePointer,
                src_size: data.count, state: nil)
            guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, algorithm) != COMPRESSION_STATUS_ERROR
            else { return nil }
            defer { compression_stream_destroy(&stream) }
            var output = Data()
            while true {
                switch compression_stream_process(&stream, 0) {
                case COMPRESSION_STATUS_OK:
                    output.append(destinationPointer, count: chunkSize - stream.dst_size)
                    stream.dst_ptr = destinationPointer
                    stream.dst_size = chunkSize
                case COMPRESSION_STATUS_END:
                    output.append(destinationPointer, count: chunkSize - stream.dst_size)
                    return output
                default: return nil
                }
            }
        }
    }
}

nonisolated extension Data {
    fileprivate mutating func appendBE<T: FixedWidthInteger>(_ value: T) {
        var be = value.bigEndian
        Swift.withUnsafeBytes(of: &be) { append(contentsOf: $0) }
    }
}

nonisolated extension Array where Element == UInt8 {
    fileprivate func readBE<T: FixedWidthInteger>(_ type: T.Type, at index: Int) -> T {
        (0..<MemoryLayout<T>.size).reduce(T.zero) { ($0 << 8) | T(self[index + $1]) }
    }
}
