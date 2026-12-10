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

private protocol LiveDanmakuTransport: AnyObject, Sendable {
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
    private enum AuthenticationReply {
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
        stop()
        session.invalidateAndCancel()
    }
    func start() {
        stateQueue.async { [weak self] in
            guard let self, self.activeTransport == nil, !self.isStopped else { return }
            self.emitDiagnostic(.serviceStarted(roomID: self.roomID))
            self.connect()
        }
    }
    func stop() {
        stateQueue.sync {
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
        guard let onDiagnosticBatch else { return }
        Task { @MainActor in onDiagnosticBatch([event]) }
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
                if let self {
                    if self.activeTransport === transport { self.activeTransport = nil }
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
    private func startHeartbeat(on transport: any LiveDanmakuTransport) async {
        heartbeatTask?.cancel()
        emitDiagnostic(.heartbeatStarted)
        heartbeatTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30), tolerance: .seconds(2))
                guard !Task.isCancelled, await self.isCurrentTransport(transport) else { return }
                do {
                    try await transport.send(Self.heartbeatPacketData)
                } catch { self.emitDiagnostic(.reconnectScheduled(error: error.localizedDescription)) }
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
                    await startHeartbeat(on: transport)
                case .rejected(let code): throw ConnectionError.authenticationRejected(code: code)
                }
            } else if !awaitsAuthentication && !hasResetReconnectAttempt {
                hasResetReconnectAttempt = true
                stateQueue.async { [weak self] in self?.reconnectAttempt = 0 }
            }
            let result = Self.parseItems(from: data, roomID: roomID, startDate: startDate)
            let batchEvents = Self.makeFrameDiagnosticEvents(for: result)
            let items = result.items
            if onDiagnosticBatch != nil || !items.isEmpty {
                let diagBatch = onDiagnosticBatch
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
    static func authenticationBody(roomID: Int, uid: Int, token: String?) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "roomid": roomID, "uid": uid, "protover": 3, "platform": "web", "type": 2, "key": token ?? "", ])
    }
    private static func authenticationReply(in data: Data) -> AuthenticationReply? {
        var reply: AuthenticationReply?
        forEachPacket(in: data) { packet in
            guard reply == nil, packet.operation == Operation.authReply else { return }
            guard let payload = try? JSONSerialization.jsonObject(with: packet.body) as? [String: Any] else {
                reply = .rejected(code: -1)
                return
            }
            let code = intValue(payload["code"]) ?? -1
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
    private static func parseJSONCommands(_ data: Data, roomID: Int, startDate: Date) -> ParseResult {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return ParseResult() }
        if let commands = object as? [[String: Any]] {
            return commands.reduce(into: ParseResult()) {
                $0.append(parseJSONCommand($1, roomID: roomID, startDate: startDate))
            }
        }
        return (object as? [String: Any]).map { parseJSONCommand($0, roomID: roomID, startDate: startDate) }
            ?? ParseResult()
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
    private static func parseJSONCommand(_ object: [String: Any], roomID: Int, startDate: Date) -> ParseResult {
        guard let command = object["cmd"] as? String, let payload = liveMessagePayload(for: command, object: object),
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
    static func parsedItems(for command: [String: Any], roomID: Int, startDate: Date) -> [DanmakuItem] {
        parseJSONCommand(command, roomID: roomID, startDate: startDate).items
    }
    private static func liveMessagePayload(for command: String, object: [String: Any]) -> LiveMessagePayload? {
        let baseCommand: Substring = command.firstIndex(of: ":").map { command[..<$0] } ?? command[...]
        let data = object["data"] as? [String: Any]
        switch baseCommand {
        case "DANMU_MSG":
            guard let info = object["info"] as? [Any], info.count > 1, let text = info[1] as? String,
                let normalizedText = normalizedMessageText(text)
            else { return nil }
            let sender = (info.indices.contains(2)
                    ? ((info[2] as? [Any]).flatMap { $0.indices.contains(1) ? ($0[1] as? String)?.trimmedNil : nil }
                        ?? senderName(in: info[2] as? [String: Any])) : nil) ?? senderName(in: data)
            let metadata = info.first as? [Any]
            let msgColor: UInt32 = {
                guard let metadata, metadata.count > 3 else { return 0xFF_FF_FF }
                if let c = metadata[3] as? UInt32 { return c }
                if let c = metadata[3] as? Int, c > 0 { return UInt32(c) }
                return 0xFF_FF_FF
            }()
            return LiveMessagePayload(text: normalizedText, color: msgColor, mode: 1, fontSize: 25, senderName: sender,
                inlineEmotes: liveDanmakuInlineEmotes(in: info, text: normalizedText))
        case "SUPER_CHAT_MESSAGE", "SUPER_CHAT_MESSAGE_JPN":
            guard let text = firstString(in: data, keys: ["message", "message_jpn", "message_trans", "msg", "content"])
            else { return nil }
            let color = firstColor(in: data, keys: ["background_bottom_color", "background_color", "message_color"],
                defaultColor: 0xFACC15)
            return LiveMessagePayload(text: text, color: color, mode: 5, fontSize: 25, senderName: senderName(in: data))
        case "DM_INTERACTION":
            guard let data else { return nil }
            let nested = data["data"] as? [String: Any]
            let keys = ["msg", "message", "content", "text", "desc"]
            guard let text = firstString(in: data, keys: keys) ?? firstString(in: nested, keys: keys) else {
                return nil
            }
            let sender = senderName(in: data) ?? senderName(in: nested)
            return LiveMessagePayload(text: textWithoutLeadingSenderName(text, senderName: sender), color: 0x7DD3FC,
                mode: 1, fontSize: 24, senderName: sender)
        case "INTERACT_WORD":
            guard let data else { return nil }
            let sender = senderName(in: data)
            if let text = firstString(in: data, keys: ["msg", "message", "content", "text"]) {
                return LiveMessagePayload(text: textWithoutLeadingSenderName(text, senderName: sender),
                    color: 0xE5E7EB, mode: 1, fontSize: 24, senderName: sender)
            }
            let action = [1: "进入直播间", 2: "关注了直播间", 3: "分享了直播间", 4: "特别关注进入直播间"][intValue(data["msg_type"]) ?? 0]
            guard let sender, let action else { return nil }
            return LiveMessagePayload(text: action, color: 0xE5E7EB, mode: 1, fontSize: 24, senderName: sender)
        case "ENTRY_EFFECT":
            guard let data, var text = firstString(in: data, keys: ["copy_writing", "msg", "content", "text"]) else {
                return nil
            }
            let sender = senderName(in: data)
            if sender != nil, text.contains("<%user_name%>") {
                text = text.replacingOccurrences(of: "<%user_name%>", with: "")
            }
            guard let normalizedText = normalizedMessageText(text) else { return nil }
            return LiveMessagePayload(text: textWithoutLeadingSenderName(normalizedText, senderName: sender),
                color: 0xFDE68A, mode: 1, fontSize: 24, senderName: sender)
        case "NOTICE_MSG":
            return firstString(in: object, keys: ["msg_common", "msg_self", "message", "msg", "content"]).map {
                LiveMessagePayload(text: $0, color: 0xFDE68A, mode: 5, fontSize: 24)
            }
        case "SEND_GIFT", "COMBO_SEND":
            guard let data, let sender = senderName(in: data),
                let giftName = firstString(in: data, keys: ["giftName", "gift_name", "gift"])
            else { return nil }
            let action = firstString(in: data, keys: ["action"]) ?? "送出"
            let count = max(1, intValue(data["num"]) ?? intValue(data["total_num"]) ?? intValue(data["combo_num"]) ?? 1)
            return LiveMessagePayload(text: "\(action) \(count > 1 ? "\(count) 个 " : "")\(giftName)", color: 0xF9A8D4,
                mode: 1, fontSize: 24, senderName: sender)
        case "GUARD_BUY":
            guard let data, let sender = senderName(in: data) else { return nil }
            let guardName = [1: "总督", 2: "提督", 3: "舰长"][intValue(data["guard_level"]) ?? 0] ?? "大航海"
            return LiveMessagePayload(
                text: "开通了\(guardName)", color: 0xFCA5A5, mode: 5, fontSize: 24, senderName: sender)
        default: return nil
        }
    }
    private static func liveDanmakuInlineEmotes(in info: [Any], text: String) -> [String: BiliInlineEmote] {
        guard let metadata = info.first as? [Any] else { return [:] }
        var emotes = [String: BiliInlineEmote]()
        func insert(_ emote: BiliInlineEmote, token: String) {
            guard let trimmedToken = token.trimmedNil else { return }
            emotes[trimmedToken] = BiliInlineEmote(
                token: trimmedToken, url: emote.url, width: emote.width, height: emote.height)
        }
        if metadata.indices.contains(13), let rawEmote = jsonDictionary(from: metadata[13]),
            let emote = liveInlineEmote(from: rawEmote, fallbackToken: text) { insert(emote, token: text) }
        guard metadata.indices.contains(15), let descriptor = jsonDictionary(from: metadata[15]) else { return emotes }
        let extra = jsonDictionary(from: descriptor["extra"]) ?? descriptor
        for (token, rawValue) in (extra["emots"] as? [String: Any]) ?? [:] {
            if let rawEmote = jsonDictionary(from: rawValue),
                let emote = liveInlineEmote(from: rawEmote, fallbackToken: token) { insert(emote, token: token) }
        }
        return emotes
    }
    private static func liveInlineEmote(from raw: [String: Any], fallbackToken: String) -> BiliInlineEmote? {
        guard let url = ["url", "gif_url", "url_webp", "url_png"].lazy.compactMap({ (raw[$0] as? String)?.trimmedNil }).first
        else { return nil }
        let token =
            ["text", "emoticon_unique", "emote"].lazy.compactMap({ (raw[$0] as? String)?.trimmedNil }).first
            ?? fallbackToken
        return BiliInlineEmote(token: token, url: url.normalizedBiliURL(), width: doubleValue(raw["width"]),
            height: doubleValue(raw["height"]))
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
    private static func jsonDictionary(from value: Any?) -> [String: Any]? {
        if let dictionary = value as? [String: Any] { return dictionary }
        guard let json = value as? String, json.utf8.count > 2 else { return nil }
        var startsWithObject = false
        for byte in json.utf8 {
            if byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D { continue }
            startsWithObject = (byte == 0x7B)
            break
        }
        guard startsWithObject, let data = json.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
    private static func doubleValue(_ value: Any?) -> Double? {
        if let v = value as? Double { return v }
        if let v = value as? NSNumber { return v.doubleValue }
        if let v = value as? String { return Double(v) }
        return nil
    }
    private static func firstString(in dictionary: [String: Any]?, keys: [String]) -> String? {
        guard let dictionary else { return nil }
        return keys.lazy.compactMap { (dictionary[$0] as? String).flatMap(normalizedMessageText) }.first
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
    private static func firstColor(in dictionary: [String: Any]?, keys: [String], defaultColor: UInt32) -> UInt32 {
        guard let dictionary else { return defaultColor }
        for key in keys {
            let value = dictionary[key]
            if let v = value as? UInt32 { return v }
            if let v = value as? Int, v > 0 { return UInt32(v) }
            if let v = value as? NSNumber, v.intValue > 0 { return UInt32(v.intValue) }
            if let v = value as? String {
                let sanitized = v.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "0x", with: "", options: .caseInsensitive)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                if !sanitized.isEmpty, let parsed = UInt32(sanitized, radix: 16) { return parsed }
            }
        }
        return defaultColor
    }
    private static func intValue(_ value: Any?) -> Int? {
        if let v = value as? Int { return v }
        if let v = value as? NSNumber { return v.intValue }
        if let v = value as? String { return Int(v) }
        return nil
    }
    private static func senderName(in dictionary: [String: Any]?) -> String? {
        guard let dictionary else { return nil }
        if let userName = firstString(in: dictionary, keys: ["uname", "user_name", "username", "name"]) {
            return userName
        }
        for key in ["user", "user_info", "userInfo", "uinfo", "base", "data"] {
            if let nested = dictionary[key] as? [String: Any], let userName = senderName(in: nested) { return userName }
        }
        return nil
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
