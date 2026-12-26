import Foundation
import zlib

nonisolated enum VideoListenPlaylistSortOrder: String, CaseIterable, Identifiable, Sendable {
    case normal, reverse, random
    var id: String { rawValue }
    private var meta: (title: String, icon: String, val: UInt64) {
        switch self {
        case .normal: ("正序", "arrow.down", 1)
        case .reverse: ("倒序", "arrow.up", 2)
        case .random: ("随机", "shuffle", 3)
        }
    }
    var title: String { meta.title }
    var systemImage: String { meta.icon }
    var listenerValue: UInt64 { meta.val }
}

nonisolated struct BiliListenerPlaylistPage: Equatable, Sendable {
    let videos: [VideoItem]
    let totalCount: Int?
    let previousToken, nextToken: String?
    let reachedStart, reachedEnd: Bool
}

nonisolated enum BiliListenerPlaylistError: LocalizedError, Equatable {
    case invalidAnchor, missingAccessKey, emptyPlaylist, invalidResponse, decompressionFailed
    case invalidHTTPStatus(Int)
    case grpcStatus(Int, String?)
    var errorDescription: String? {
        switch self {
        case .invalidAnchor: return "当前视频缺少官方播放列表所需的信息"
        case .missingAccessKey: return "当前播放账号没有可用的 App 登录凭据"
        case .invalidHTTPStatus(let status): return "官方听视频接口 HTTP \(status)"
        case .grpcStatus(let status, let message):
            let detail = message?.trimmedNil
            return detail.map { "官方听视频接口 gRPC \(status)：\($0)" } ?? "官方听视频接口 gRPC \(status)"
        case .emptyPlaylist: return "官方听视频接口没有返回其他可播放内容"
        case .invalidResponse: return "官方听视频接口返回了无法识别的数据"
        case .decompressionFailed: return "官方听视频接口返回的数据解压失败"
        }
    }
    var diagnosticReason: String {
        switch self {
        case .invalidAnchor: "invalidAnchor"
        case .missingAccessKey: "missingAccessKey"
        case .invalidHTTPStatus(let status): "http\(status)"
        case .grpcStatus(let status, _): "grpc\(status)"
        case .emptyPlaylist: "emptyPlaylist"
        case .invalidResponse: "invalidResponse"
        case .decompressionFailed: "decompressionFailed"
        }
    }
}

nonisolated enum BiliListenerPlaylistCodec {
    static let endpointPath = "/bilibili.app.listener.v1.Listener/Playlist"
    static func encodeRequest(aid: Int, cid: Int?, cursor: String?, sortOrder: VideoListenPlaylistSortOrder,
        pageSize: Int = 20) throws -> Data {
        guard aid > 0 else { throw BiliListenerPlaylistError.invalidAnchor }
        let normalizedCursor = cursor?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isInitialRequest = normalizedCursor?.isEmpty != false
        if isInitialRequest, (cid ?? 0) <= 0 { throw BiliListenerPlaylistError.invalidAnchor }
        var request = BiliProtoWriter()
        if isInitialRequest { request.appendVarint(field: 1, value: 5) }
        request.appendVarint(field: 2, value: UInt64(aid))
        if isInitialRequest, let cid, cid > 0 {
            request.appendMessage(field: 3) { anchor in
                anchor.appendVarint(field: 1, value: 1)
                anchor.appendVarint(field: 3, value: UInt64(aid))
                anchor.appendVarint(field: 4, value: UInt64(cid))
            }
        }
        request.appendMessage(field: 5) { playerArgs in
            playerArgs.appendVarint(field: 1, value: 80)
            playerArgs.appendVarint(field: 3, value: 4_048)
            playerArgs.appendVarint(field: 4, value: 2)
            playerArgs.appendVarint(field: 5, value: 1)
        }
        request.appendMessage(field: 7) { $0.appendVarint(field: 1, value: sortOrder.listenerValue) }
        request.appendMessage(field: 8) { pagination in
            pagination.appendVarint(field: 1, value: UInt64(max(pageSize, 1)))
            if let normalizedCursor, !normalizedCursor.isEmpty {
                pagination.appendString(field: 2, value: normalizedCursor)
            }
        }
        return request.data
    }
    static func decodeResponse(_ data: Data) throws -> BiliListenerPlaylistPage {
        try BiliProtoReader.withPinnedData(data) { reader in
            var totalCount: Int?
            var reachedStart = false
            var reachedEnd = false
            var items = [BiliListenerDetailItem]()
            var previous: String?
            var next: String?
            while !reader.isAtEnd {
                let key = try reader.readKey()
                switch (key.field, key.wire) {
                case (1, .varint): totalCount = Int(clamping: try reader.readVarint())
                case (2, .varint): reachedStart = try reader.readVarint() != 0
                case (3, .varint): reachedEnd = try reader.readVarint() != 0
                case (4, .lengthDelimited): items.append(try decodeDetailItem(reader.readSubmessage()))
                case (7, .lengthDelimited):
                    var pag = try reader.readSubmessage()
                    while !pag.isAtEnd {
                        let pk = try pag.readKey()
                        switch (pk.field, pk.wire) {
                        case (1, .lengthDelimited): next = try pag.readString()
                        case (2, .lengthDelimited): previous = try pag.readString()
                        default: try pag.skipField(wire: pk.wire)
                        }
                    }
                default: try reader.skipField(wire: key.wire)
                }
            }
            return BiliListenerPlaylistPage(videos: items.compactMap(\.videoItem), totalCount: totalCount,
                previousToken: reachedStart ? nil : previous?.trimmedNil, nextToken: reachedEnd ? nil : next?.trimmedNil,
                reachedStart: reachedStart, reachedEnd: reachedEnd)
        }
    }
    static func frame(_ message: Data) -> Data {
        var framed = Data([0])
        var beLen = UInt32(clamping: message.count).bigEndian
        withUnsafeBytes(of: &beLen) { framed.append(contentsOf: $0) }
        framed.append(message)
        return framed
    }
    static func unframe(_ data: Data) throws -> Data {
        let count = data.count
        guard count >= 5 else { throw BiliListenerPlaylistError.invalidResponse }
        let frameHeader: (compressed: UInt8, startOffset: Int, endOffset: Int)? = try data.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            var index = 0
            while index + 5 <= count {
                let compressed = bytes[index]
                let length = Int(bytes[index + 1]) << 24 | Int(bytes[index + 2]) << 16 | Int(bytes[index + 3]) << 8
                    | Int(bytes[index + 4])
                let payloadStart = index + 5
                guard length >= 0, length <= count - payloadStart else {
                    throw BiliListenerPlaylistError.invalidResponse
                }
                let payloadEnd = payloadStart + length
                if length > 0 { return (compressed, payloadStart, payloadEnd) }
                index = payloadEnd
            }
            return nil
        }
        guard let (compressed, startOffset, endOffset) = frameHeader else {
            throw BiliListenerPlaylistError.invalidResponse
        }
        let base = data.startIndex
        let payload = data[(base + startOffset)..<(base + endOffset)]
        switch compressed {
        case 0: return payload
        case 1: return try inflateGZIP(payload)
        default: throw BiliListenerPlaylistError.invalidResponse
        }
    }
    static func grpcHeaders(accessKey: String, buvid: String, networkClass: PlaybackEnvironment.NetworkClass,
        traceID: String) -> [String: String] {
        let profile = BiliAppSigner.Profile.androidHD
        let sessionID = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
        let build = UInt64(profile.build) ?? 2_001_100
        let resolvedBuvid = buvid.isEmpty ? "11111111111111111111111111111111" : buvid
        var device = BiliProtoWriter()
        device.appendVarint(field: 1, value: 5)
        device.appendVarint(field: 2, value: build)
        for (f, v) in [(3, resolvedBuvid), (4, profile.mobiApp), (5, profile.platform), (6, "android"),
            (7, profile.channel), (8, "android"), (9, "android"), (10, "15"), (13, profile.appVersion)] {
            device.appendString(field: f, value: v)
        }
        var network = BiliProtoWriter()
        network.appendVarint(field: 1,
            value: networkClass == .wifi ? 1 : ((networkClass == .cellular || networkClass == .constrained) ? 2 : 0))
        var localeID = BiliProtoWriter()
        localeID.appendString(field: 1, value: "zh")
        localeID.appendString(field: 2, value: "Hans")
        localeID.appendString(field: 3, value: "CN")
        var locale = BiliProtoWriter()
        locale.appendMessage(field: 1, data: localeID.data)
        locale.appendMessage(field: 2, data: localeID.data)
        locale.appendString(field: 4, value: "Asia/Shanghai")
        var fawkes = BiliProtoWriter()
        fawkes.appendString(field: 1, value: profile.mobiApp)
        fawkes.appendString(field: 2, value: "prod")
        fawkes.appendString(field: 3, value: sessionID)
        var metadata = BiliProtoWriter()
        if !accessKey.isEmpty { metadata.appendString(field: 1, value: accessKey) }
        metadata.appendString(field: 2, value: profile.mobiApp)
        metadata.appendString(field: 3, value: "android")
        metadata.appendVarint(field: 4, value: build)
        metadata.appendString(field: 5, value: profile.channel)
        metadata.appendString(field: 6, value: resolvedBuvid)
        metadata.appendString(field: 7, value: profile.platform)
        var headers: [String: String] = ["Accept": "application/grpc", "Content-Type": "application/grpc",
            "grpc-encoding": "gzip", "grpc-accept-encoding": "gzip,identity", "gzip-accept-encoding": "gzip,identity",
            "grpc-timeout": "15S", "buvid": resolvedBuvid, "bili-http-engine": "cronet", "x-bili-gaia-vtoken": "",
            "x-bili-aurora-zone": "", "x-bili-trace-id": traceID, "x-bili-exps-bin": "",
            "x-bili-device-bin": device.data.base64EncodedString(),
            "x-bili-network-bin": network.data.base64EncodedString(),
            "x-bili-locale-bin": locale.data.base64EncodedString(),
            "x-bili-fawkes-req-bin": fawkes.data.base64EncodedString(),
            "x-bili-metadata-bin": metadata.data.base64EncodedString()]
        if !accessKey.isEmpty { headers["authorization"] = "identify_v1 \(accessKey)" }
        return headers
    }
    private static func decodeDetailItem(_ initialReader: BiliProtoReader) throws -> BiliListenerDetailItem {
        var reader = initialReader
        var result = BiliListenerDetailItem()
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited):
                var item = try reader.readSubmessage()
                while !item.isAtEnd {
                    let ik = try item.readKey()
                    switch (ik.field, ik.wire) {
                    case (3, .varint): result.itemAID = try item.readVarint()
                    case (4, .varint): result.cids.append(try item.readVarint())
                    case (4, .lengthDelimited):
                        var packed = try item.readSubmessage()
                        while !packed.isAtEnd { result.cids.append(try packed.readVarint()) }
                    default: try item.skipField(wire: ik.wire)
                    }
                }
            case (2, .lengthDelimited):
                var arc = try reader.readSubmessage()
                while !arc.isAtEnd {
                    let ak = try arc.readKey()
                    switch (ak.field, ak.wire) {
                    case (1, .varint): result.archiveAID = try arc.readVarint()
                    case (2, .lengthDelimited): result.title = try arc.readString()
                    case (3, .lengthDelimited): result.cover = try arc.readString()
                    case (4, .lengthDelimited): result.desc = try arc.readString()
                    case (5, .varint): result.duration = try arc.readVarint()
                    case (8, .varint): result.publishTimestamp = try arc.readVarint()
                    case (9, .lengthDelimited): result.displayedOID = try arc.readString()
                    default: try arc.skipField(wire: ak.wire)
                    }
                }
            case (3, .lengthDelimited):
                var pr = try reader.readSubmessage()
                var cid: UInt64 = 0
                var title = ""
                var duration: UInt64 = 0
                var page = 0
                while !pr.isAtEnd {
                    let pk = try pr.readKey()
                    switch (pk.field, pk.wire) {
                    case (2, .varint): cid = try pr.readVarint()
                    case (3, .lengthDelimited): title = try pr.readString()
                    case (4, .varint): duration = try pr.readVarint()
                    case (5, .varint): page = Int(clamping: try pr.readVarint())
                    default: try pr.skipField(wire: pk.wire)
                    }
                }
                result.parts.append((cid, title, duration, page))
            case (4, .lengthDelimited):
                var ow = try reader.readSubmessage()
                while !ow.isAtEnd {
                    let ok = try ow.readKey()
                    switch (ok.field, ok.wire) {
                    case (1, .varint): result.ownerMID = try ow.readVarint()
                    case (2, .lengthDelimited): result.ownerName = try ow.readString()
                    case (3, .lengthDelimited): result.ownerAvatar = try ow.readString()
                    default: try ow.skipField(wire: ok.wire)
                    }
                }
            default: try reader.skipField(wire: key.wire)
            }
        }
        return result
    }
    private static func inflateGZIP(_ data: Data) throws -> Data {
        guard !data.isEmpty else { return Data() }
        var stream = z_stream()
        guard inflateInit2_(&stream, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw BiliListenerPlaylistError.decompressionFailed
        }
        defer { inflateEnd(&stream) }
        return try data.withUnsafeBytes { sourceBuffer in
            guard let source = sourceBuffer.bindMemory(to: Bytef.self).baseAddress else {
                throw BiliListenerPlaylistError.decompressionFailed
            }
            stream.next_in = UnsafeMutablePointer(mutating: source)
            stream.avail_in = uInt(data.count)
            let chunkSize = 32 * 1_024
            let destination = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
            defer { destination.deallocate() }
            var output = Data()
            while true {
                stream.next_out = destination
                stream.avail_out = uInt(chunkSize)
                let status = inflate(&stream, Z_NO_FLUSH)
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 { output.append(destination, count: produced) }
                switch status {
                case Z_STREAM_END: return output
                case Z_OK: continue
                default: throw BiliListenerPlaylistError.decompressionFailed
                }
            }
        }
    }
}

nonisolated private struct BiliListenerDetailItem {
    var itemAID: UInt64 = 0
    var cids = [UInt64]()
    var archiveAID: UInt64 = 0
    var title = ""
    var cover = ""
    var desc = ""
    var duration: UInt64 = 0
    var publishTimestamp: UInt64 = 0
    var displayedOID = ""
    var parts = [(cid: UInt64, title: String, duration: UInt64, page: Int)]()
    var ownerMID: UInt64 = 0
    var ownerName = ""
    var ownerAvatar = ""
    var videoItem: VideoItem? {
        let resolvedAID = archiveAID > 0 ? archiveAID : itemAID
        guard resolvedAID > 0, resolvedAID <= UInt64(Int.max) else { return nil }
        let aid = Int(resolvedAID)
        let oid = displayedOID.trimmingCharacters(in: .whitespacesAndNewlines)
        let bvid = oid.hasPrefix("BV") || oid.hasPrefix("av") ? oid : "av\(aid)"
        let resolvedParts = parts.compactMap { part -> VideoPage? in
            guard part.cid > 0, part.cid <= UInt64(Int.max) else { return nil }
            return VideoPage(cid: Int(part.cid), page: part.page > 0 ? part.page : nil, part: part.title.emptyToNil,
                duration: part.duration > 0 ? Int(clamping: part.duration) : nil, dimension: nil)
        }
        let firstCID = cids.first ?? parts.first?.cid
        let owner: VideoOwner? = (ownerMID > 0 || !ownerName.isEmpty)
            ? VideoOwner(mid: Int(clamping: ownerMID), name: ownerName.emptyToNil ?? "Unknown", face: ownerAvatar.emptyToNil)
            : nil
        return VideoItem(
            bvid: bvid, aid: aid, title: title.trimmedNil ?? "视频 \(aid)", pic: cover.emptyToNil, desc: desc.emptyToNil,
            duration: duration > 0 ? Int(clamping: duration) : nil,
            pubdate: publishTimestamp > 0 ? Int(clamping: publishTimestamp) : nil, owner: owner, stat: nil,
            cid: firstCID.flatMap { $0 > 0 ? Int(clamping: $0) : nil },
            pages: resolvedParts.isEmpty ? nil : resolvedParts, dimension: nil)
    }
}
