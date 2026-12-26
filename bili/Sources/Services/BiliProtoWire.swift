import Foundation

// MARK: - Protobuf Wire Primitives

nonisolated enum BiliProtoWire: Int {
    case varint = 0
    case fixed64 = 1
    case lengthDelimited = 2
    case fixed32 = 5
}

nonisolated struct BiliProtoWriter {
    private(set) var data = Data()
    mutating func appendVarint(field: Int, value: UInt64) {
        appendRawVarint(UInt64(field << 3) | UInt64(BiliProtoWire.varint.rawValue))
        appendRawVarint(value)
    }
    mutating func appendDouble(field: Int, value: Double) {
        appendRawVarint(UInt64(field << 3) | UInt64(BiliProtoWire.fixed64.rawValue))
        var bits = value.bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
    }
    mutating func appendString(field: Int, value: String) { appendMessage(field: field, data: Data(value.utf8)) }
    mutating func appendMessage(field: Int, data: Data) {
        appendRawVarint(UInt64(field << 3) | UInt64(BiliProtoWire.lengthDelimited.rawValue))
        appendRawVarint(UInt64(data.count))
        self.data.append(data)
    }
    mutating func appendMessage(field: Int, build: (inout BiliProtoWriter) -> Void) {
        var nested = BiliProtoWriter()
        build(&nested)
        appendMessage(field: field, data: nested.data)
    }
    private mutating func appendRawVarint(_ value: UInt64) {
        var value = value
        while value >= 0x80 {
            data.append(UInt8(value & 0x7F) | 0x80)
            value >>= 7
        }
        data.append(UInt8(value))
    }
}

nonisolated struct BiliProtoReader {
    private let pinnedBase: UnsafePointer<UInt8>?
    private let storage: Data?
    private var index: Int
    private let endIndex: Int

    /// Zero-copy, zero-`Data`-subscript-dispatch, zero-ARC-submessage fast path for synchronous protobuf decoding.
    /// Neither the reader nor any submessage readers derived from it may escape `body`.
    static func withPinnedData<T>(_ data: Data, _ body: (inout BiliProtoReader) throws -> T) rethrows -> T {
        try data.withUnsafeBytes { rawBuffer in
            let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress
            var reader = BiliProtoReader(pinnedBase: base, index: 0, endIndex: rawBuffer.count)
            return try body(&reader)
        }
    }

    init(data: Data) {
        self.pinnedBase = nil
        self.storage = data
        self.index = data.startIndex
        self.endIndex = data.endIndex
    }
    init(bytes: [UInt8]) {
        self.pinnedBase = nil
        self.storage = Data(bytes)
        self.index = 0
        self.endIndex = bytes.count
    }
    init(bytes: [UInt8], range: Range<Int>) {
        self.pinnedBase = nil
        self.storage = Data(bytes[range])
        self.index = 0
        self.endIndex = range.count
    }
    private init(pinnedBase: UnsafePointer<UInt8>?, index: Int, endIndex: Int) {
        self.pinnedBase = pinnedBase
        self.storage = nil
        self.index = index
        self.endIndex = endIndex
    }
    private init(storage: Data, range: Range<Data.Index>) {
        self.pinnedBase = nil
        self.storage = storage
        self.index = range.lowerBound
        self.endIndex = range.upperBound
    }
    var isAtEnd: Bool { index >= endIndex }
    mutating func readKey() throws -> (field: Int, wire: BiliProtoWire) {
        let rawKey = try readVarint()
        guard let wire = BiliProtoWire(rawValue: Int(rawKey & 0x7)), Int(rawKey >> 3) > 0 else {
            throw BiliListenerPlaylistError.invalidResponse
        }
        return (Int(rawKey >> 3), wire)
    }
    mutating func readVarint() throws -> UInt64 {
        guard index < endIndex else { throw BiliListenerPlaylistError.invalidResponse }
        if let base = pinnedBase {
            let first = base[index]
            index += 1
            if first < 0x80 { return UInt64(first) }
            var result = UInt64(first & 0x7F)
            var shift: UInt64 = 7
            while shift < 64 {
                guard index < endIndex else { throw BiliListenerPlaylistError.invalidResponse }
                let byte = base[index]
                index += 1
                result |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return result }
                shift += 7
            }
            throw BiliListenerPlaylistError.invalidResponse
        }
        guard let storage else { throw BiliListenerPlaylistError.invalidResponse }
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while shift < 64 {
            guard index < endIndex else { throw BiliListenerPlaylistError.invalidResponse }
            let byte = storage[index]
            index += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
        throw BiliListenerPlaylistError.invalidResponse
    }
    mutating func readLengthDelimitedRange() throws -> Range<Data.Index> {
        let rawLength = try readVarint()
        guard rawLength <= UInt64(endIndex - index) else { throw BiliListenerPlaylistError.invalidResponse }
        let length = Int(rawLength)
        let range = index..<(index + length)
        index += length
        return range
    }
    mutating func readSubmessage() throws -> BiliProtoReader {
        let range = try readLengthDelimitedRange()
        if let base = pinnedBase {
            return BiliProtoReader(pinnedBase: base, index: range.lowerBound, endIndex: range.upperBound)
        }
        guard let storage else { throw BiliListenerPlaylistError.invalidResponse }
        return BiliProtoReader(storage: storage, range: range)
    }
    mutating func readLengthDelimited() throws -> [UInt8] {
        let range = try readLengthDelimitedRange()
        if range.isEmpty { return [] }
        if let base = pinnedBase {
            return Array(UnsafeBufferPointer(start: base.advanced(by: range.lowerBound), count: range.count))
        }
        guard let storage else { throw BiliListenerPlaylistError.invalidResponse }
        return Array(storage[range])
    }
    mutating func readString() throws -> String {
        let range = try readLengthDelimitedRange()
        if range.isEmpty { return "" }
        if let base = pinnedBase {
            return String(
                decoding: UnsafeBufferPointer(start: base.advanced(by: range.lowerBound), count: range.count),
                as: UTF8.self)
        }
        guard let storage else { throw BiliListenerPlaylistError.invalidResponse }
        return String(decoding: storage[range], as: UTF8.self)
    }
    mutating func readFixed64() throws -> UInt64 {
        guard endIndex - index >= 8 else { throw BiliListenerPlaylistError.invalidResponse }
        var result: UInt64 = 0
        if let base = pinnedBase {
            for offset in 0..<8 { result |= UInt64(base[index + offset]) << UInt64(offset * 8) }
        } else if let storage {
            for offset in 0..<8 { result |= UInt64(storage[index + offset]) << UInt64(offset * 8) }
        } else {
            throw BiliListenerPlaylistError.invalidResponse
        }
        index += 8
        return result
    }
    mutating func readDouble() throws -> Double { Double(bitPattern: try readFixed64()) }
    mutating func skipField(wire: BiliProtoWire) throws {
        switch wire {
        case .varint: _ = try readVarint()
        case .fixed64: try skip(8)
        case .lengthDelimited:
            let rawLength = try readVarint()
            guard rawLength <= UInt64(endIndex - index) else { throw BiliListenerPlaylistError.invalidResponse }
            try skip(Int(rawLength))
        case .fixed32: try skip(4)
        }
    }
    private mutating func skip(_ count: Int) throws {
        guard count >= 0, count <= endIndex - index else { throw BiliListenerPlaylistError.invalidResponse }
        index += count
    }
}
