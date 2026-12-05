import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import OSLog
import QuartzCore
import Vision
import zlib

private let smartMaskLogger = Logger(subsystem: "cc.bili", category: "DanmakuSmartMask")

nonisolated enum DanmakuMaskEncoding: UInt8, Sendable, Equatable {
    case mobMaskBitmap = 1
    case webMaskSVG = 2
}

nonisolated struct DanmakuMaskFileHeader: Sendable, Equatable {
    let version: UInt32
    let encoding: DanmakuMaskEncoding
    let segmentCount: Int
    var headerTotalBytes: Int { 16 + segmentCount * 16 }
}

nonisolated struct DanmakuMaskSegmentEntry: Sendable, Equatable {
    let index: Int
    let startTimeMilliseconds: UInt64
    let byteOffset: UInt64
    let byteEndOffset: UInt64?
}

nonisolated struct DanmakuMaskDecodedFrame: @unchecked Sendable {
    enum Content {
        case vector(path: CGPath, viewBox: CGSize, isFullOpaque: Bool)
        case bitmap(image: CGImage, size: CGSize, isFullOpaque: Bool)
    }

    let ptsMilliseconds: UInt64
    let content: Content

    var ptsSeconds: Double { Double(ptsMilliseconds) / 1000.0 }
    var isFullOpaque: Bool {
        switch content {
        case .vector(_, _, let opaque), .bitmap(_, _, let opaque):
            return opaque
        }
    }
}

nonisolated enum DanmakuMaskParseError: Error, Equatable {
    case invalidMagic
    case unsupportedEncoding(UInt8)
    case truncatedData
    case invalidSegmentCount
    case decompressionFailed
}

// MARK: - Lightweight SVG Path Parser for Bilibili WebMask (Potrace Output)

nonisolated enum DanmakuSVGMaskParser {
    static func parse(svg: String) -> (path: CGPath, viewBox: CGSize, isFullOpaque: Bool)? {
        let viewBox = extractViewBox(from: svg)
        guard viewBox.width > 0, viewBox.height > 0 else { return nil }
        let groupTransform = extractGroupTransform(from: svg)

        let combined = CGMutablePath()
        var pathCount = 0
        var hasCurves = false
        var allVerticesInViewBox: [CGPoint] = []
        var searchRange = svg.startIndex..<svg.endIndex

        while let pathTagRange = svg.range(of: "<path", options: .caseInsensitive, range: searchRange) {
            guard let tagEnd = svg.range(of: ">", range: pathTagRange.upperBound..<svg.endIndex) else { break }
            let tagSlice = svg[pathTagRange.upperBound..<tagEnd.lowerBound]
            searchRange = tagEnd.upperBound..<svg.endIndex
            guard let dValue = extractAttribute("d", from: tagSlice) else { continue }
            let parsed = appendPathCommands(
                dValue, into: combined, transform: groupTransform, collectVertices: &allVerticesInViewBox)
            if parsed.didEmitSubpath {
                pathCount += 1
                if parsed.hasCurves { hasCurves = true }
            }
        }

        guard pathCount > 0 else { return nil }
        let bbox = combined.boundingBoxOfPath
        let margin = 0.03 * min(viewBox.width, viewBox.height)
        let isFullOpaque: Bool
        if pathCount == 1, !hasCurves, !allVerticesInViewBox.isEmpty,
            bbox.width >= viewBox.width * 0.96, bbox.height >= viewBox.height * 0.96
        {
            isFullOpaque = allVerticesInViewBox.allSatisfy { pt in
                pt.x <= margin || pt.x >= viewBox.width - margin || pt.y <= margin || pt.y >= viewBox.height - margin
            }
        } else {
            isFullOpaque = false
        }
        return (combined, viewBox, isFullOpaque)
    }

    private static func extractViewBox(from svg: String) -> CGSize {
        if let raw = extractAttribute("viewBox", from: svg[...]) {
            let nums = raw.split(whereSeparator: { $0.isWhitespace || $0 == "," }).compactMap { Double($0) }
            if nums.count == 4, nums[2] > 0, nums[3] > 0 {
                return CGSize(width: nums[2], height: nums[3])
            }
        }
        let width = extractAttribute("width", from: svg[...]).flatMap(parseNumericLength) ?? 320
        let height = extractAttribute("height", from: svg[...]).flatMap(parseNumericLength) ?? 180
        return CGSize(width: width > 0 ? width : 320, height: height > 0 ? height : 180)
    }

    private static func parseNumericLength(_ raw: String) -> Double? {
        var prefix = ""
        for ch in raw.trimmingCharacters(in: .whitespacesAndNewlines) {
            if ch.isNumber || ch == "." || ch == "-" || ch == "+" {
                prefix.append(ch)
            } else {
                break
            }
        }
        return Double(prefix)
    }

    private static func extractGroupTransform(from svg: String) -> CGAffineTransform {
        guard let gRange = svg.range(of: "<g", options: .caseInsensitive),
            let gEnd = svg.range(of: ">", range: gRange.upperBound..<svg.endIndex),
            let raw = extractAttribute("transform", from: svg[gRange.upperBound..<gEnd.lowerBound])
        else { return .identity }

        var transform = CGAffineTransform.identity
        var cursor = raw.startIndex
        while cursor < raw.endIndex {
            if let openParen = raw[cursor...].firstIndex(of: "("),
                let closeParen = raw[openParen...].firstIndex(of: ")")
            {
                let name = raw[cursor..<openParen].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let argsRaw = raw[raw.index(after: openParen)..<closeParen]
                let args = argsRaw.split(whereSeparator: { $0.isWhitespace || $0 == "," }).compactMap { Double($0) }
                if name == "translate", !args.isEmpty {
                    let tx = args[0]
                    let ty = args.count > 1 ? args[1] : 0
                    transform = transform.translatedBy(x: tx, y: ty)
                } else if name == "scale", !args.isEmpty {
                    let sx = args[0]
                    let sy = args.count > 1 ? args[1] : sx
                    transform = transform.scaledBy(x: sx, y: sy)
                }
                cursor = raw.index(after: closeParen)
            } else {
                break
            }
        }
        return transform
    }

    private static func extractAttribute(_ name: String, from slice: Substring) -> String? {
        let lowerName = name.lowercased()
        var idx = slice.startIndex
        while idx < slice.endIndex {
            while idx < slice.endIndex, slice[idx].isWhitespace { idx = slice.index(after: idx) }
            let keyStart = idx
            while idx < slice.endIndex, slice[idx] != "=", !slice[idx].isWhitespace {
                idx = slice.index(after: idx)
            }
            let key = slice[keyStart..<idx].lowercased()
            while idx < slice.endIndex, slice[idx].isWhitespace { idx = slice.index(after: idx) }
            guard idx < slice.endIndex, slice[idx] == "=" else {
                if idx < slice.endIndex { idx = slice.index(after: idx) }
                continue
            }
            idx = slice.index(after: idx)
            while idx < slice.endIndex, slice[idx].isWhitespace { idx = slice.index(after: idx) }
            guard idx < slice.endIndex else { break }
            let quote = slice[idx]
            if quote == "\"" || quote == "'" {
                let valStart = slice.index(after: idx)
                guard let valEnd = slice[valStart...].firstIndex(of: quote) else { break }
                if key == lowerName { return String(slice[valStart..<valEnd]) }
                idx = slice.index(after: valEnd)
            } else {
                let valStart = idx
                while idx < slice.endIndex, !slice[idx].isWhitespace { idx = slice.index(after: idx) }
                if key == lowerName { return String(slice[valStart..<idx]) }
            }
        }
        return nil
    }

    private enum PathToken {
        case command(Character)
        case number(Double)
    }

    private static func tokenizePathData(_ d: String) -> [PathToken] {
        var tokens: [PathToken] = []
        tokens.reserveCapacity(d.count / 3)
        let bytes = Array(d.utf8)
        let count = bytes.count
        var i = 0
        while i < count {
            let b = bytes[i]
            if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x2C {
                i += 1
                continue
            }
            if (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) {
                if b != 0x65 && b != 0x45 { // not 'e'/'E'
                    tokens.append(.command(Character(UnicodeScalar(b))))
                    i += 1
                    continue
                }
            }
            // Parse number: [+-]?([0-9]*\.[0-9]+|[0-9]+\.?)[eE[+-]?[0-9]+]?
            let start = i
            if b == 0x2B || b == 0x2D { i += 1 }
            var hasDot = false
            var hasDigit = false
            while i < count {
                let c = bytes[i]
                if c >= 0x30 && c <= 0x39 {
                    hasDigit = true
                    i += 1
                } else if c == 0x2E, !hasDot {
                    hasDot = true
                    i += 1
                } else {
                    break
                }
            }
            if hasDigit, i < count, bytes[i] == 0x65 || bytes[i] == 0x45 {
                let expIdx = i
                i += 1
                if i < count, bytes[i] == 0x2B || bytes[i] == 0x2D { i += 1 }
                var expDigits = false
                while i < count, bytes[i] >= 0x30 && bytes[i] <= 0x39 {
                    expDigits = true
                    i += 1
                }
                if !expDigits { i = expIdx }
            }
            if hasDigit, let val = Double(String(decoding: bytes[start..<i], as: UTF8.self)) {
                tokens.append(.number(val))
            } else if i == start {
                i += 1
            }
        }
        return tokens
    }

    private static func appendPathCommands(
        _ d: String, into path: CGMutablePath, transform: CGAffineTransform, collectVertices: inout [CGPoint]
    ) -> (didEmitSubpath: Bool, hasCurves: Bool) {
        let tokens = tokenizePathData(d)
        guard !tokens.isEmpty else { return (false, false) }

        var idx = 0
        var current = CGPoint.zero
        var subpathStart = CGPoint.zero
        var lastCubicControl: CGPoint?
        var lastQuadControl: CGPoint?
        var activeCommand: Character = "M"
        var didEmit = false
        var hasCurves = false

        func nextNumber() -> Double? {
            guard idx < tokens.count, case .number(let val) = tokens[idx] else { return nil }
            idx += 1
            return val
        }
        func peekIsNumber() -> Bool {
            guard idx < tokens.count, case .number = tokens[idx] else { return false }
            return true
        }
        func recordPoint(_ pt: CGPoint) {
            collectVertices.append(pt.applying(transform))
        }

        while idx < tokens.count {
            if case .command(let cmd) = tokens[idx] {
                activeCommand = cmd
                idx += 1
                if cmd == "Z" || cmd == "z" {
                    path.closeSubpath()
                    current = subpathStart
                    lastCubicControl = nil
                    lastQuadControl = nil
                    continue
                }
            }

            switch activeCommand {
            case "M", "m":
                guard let x = nextNumber(), let y = nextNumber() else { break }
                let target = activeCommand == "m" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.move(to: target, transform: transform)
                current = target
                subpathStart = target
                didEmit = true
                recordPoint(target)
                lastCubicControl = nil
                lastQuadControl = nil
                activeCommand = (activeCommand == "m") ? "l" : "L"

            case "L", "l":
                while peekIsNumber() {
                    guard let x = nextNumber(), let y = nextNumber() else { break }
                    let target = activeCommand == "l" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                    path.addLine(to: target, transform: transform)
                    current = target
                    didEmit = true
                    recordPoint(target)
                }
                lastCubicControl = nil
                lastQuadControl = nil

            case "H", "h":
                while let x = nextNumber() {
                    let targetX = activeCommand == "h" ? current.x + x : x
                    let target = CGPoint(x: targetX, y: current.y)
                    path.addLine(to: target, transform: transform)
                    current = target
                    didEmit = true
                    recordPoint(target)
                }
                lastCubicControl = nil
                lastQuadControl = nil

            case "V", "v":
                while let y = nextNumber() {
                    let targetY = activeCommand == "v" ? current.y + y : y
                    let target = CGPoint(x: current.x, y: targetY)
                    path.addLine(to: target, transform: transform)
                    current = target
                    didEmit = true
                    recordPoint(target)
                }
                lastCubicControl = nil
                lastQuadControl = nil

            case "C", "c":
                while peekIsNumber() {
                    guard let x1 = nextNumber(), let y1 = nextNumber(),
                        let x2 = nextNumber(), let y2 = nextNumber(),
                        let x = nextNumber(), let y = nextNumber()
                    else { break }
                    let isRel = activeCommand == "c"
                    let c1 = isRel ? CGPoint(x: current.x + x1, y: current.y + y1) : CGPoint(x: x1, y: y1)
                    let c2 = isRel ? CGPoint(x: current.x + x2, y: current.y + y2) : CGPoint(x: x2, y: y2)
                    let target = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                    path.addCurve(to: target, control1: c1, control2: c2, transform: transform)
                    current = target
                    lastCubicControl = c2
                    lastQuadControl = nil
                    didEmit = true
                    hasCurves = true
                }

            case "S", "s":
                while peekIsNumber() {
                    guard let x2 = nextNumber(), let y2 = nextNumber(),
                        let x = nextNumber(), let y = nextNumber()
                    else { break }
                    let isRel = activeCommand == "s"
                    let c1 = lastCubicControl.map {
                        CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y)
                    } ?? current
                    let c2 = isRel ? CGPoint(x: current.x + x2, y: current.y + y2) : CGPoint(x: x2, y: y2)
                    let target = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                    path.addCurve(to: target, control1: c1, control2: c2, transform: transform)
                    current = target
                    lastCubicControl = c2
                    lastQuadControl = nil
                    didEmit = true
                    hasCurves = true
                }

            case "Q", "q":
                while peekIsNumber() {
                    guard let x1 = nextNumber(), let y1 = nextNumber(),
                        let x = nextNumber(), let y = nextNumber()
                    else { break }
                    let isRel = activeCommand == "q"
                    let c1 = isRel ? CGPoint(x: current.x + x1, y: current.y + y1) : CGPoint(x: x1, y: y1)
                    let target = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                    path.addQuadCurve(to: target, control: c1, transform: transform)
                    current = target
                    lastQuadControl = c1
                    lastCubicControl = nil
                    didEmit = true
                    hasCurves = true
                }

            case "T", "t":
                while peekIsNumber() {
                    guard let x = nextNumber(), let y = nextNumber() else { break }
                    let c1 = lastQuadControl.map {
                        CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y)
                    } ?? current
                    let target = activeCommand == "t" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                    path.addQuadCurve(to: target, control: c1, transform: transform)
                    current = target
                    lastQuadControl = c1
                    lastCubicControl = nil
                    didEmit = true
                    hasCurves = true
                }

            default:
                while peekIsNumber() { _ = nextNumber() }
            }
        }
        return (didEmit, hasCurves)
    }
}

// MARK: - Bilibili WebMask / MobMask Binary Parser

nonisolated enum DanmakuWebMaskBinaryParser {
    private static let magic: [UInt8] = [0x4D, 0x41, 0x53, 0x4B] // "MASK"
    private static let dataURIBase64Prefix = Data("data:image/svg+xml;base64,".utf8)

    static func parseHeader(_ data: Data) throws -> DanmakuMaskFileHeader {
        guard data.count >= 16 else { throw DanmakuMaskParseError.truncatedData }
        guard data[0] == magic[0], data[1] == magic[1], data[2] == magic[2], data[3] == magic[3] else {
            throw DanmakuMaskParseError.invalidMagic
        }
        let version = readUInt32BE(data, at: 4)
        let rawEncoding = data[8]
        guard let encoding = DanmakuMaskEncoding(rawValue: rawEncoding) else {
            throw DanmakuMaskParseError.unsupportedEncoding(rawEncoding)
        }
        let segmentCount = Int(readUInt32BE(data, at: 12))
        guard segmentCount > 0, segmentCount <= 10_000 else {
            throw DanmakuMaskParseError.invalidSegmentCount
        }
        return DanmakuMaskFileHeader(version: version, encoding: encoding, segmentCount: segmentCount)
    }

    static func parseSegmentTable(_ data: Data, header: DanmakuMaskFileHeader) throws -> [DanmakuMaskSegmentEntry] {
        guard data.count >= header.headerTotalBytes else { throw DanmakuMaskParseError.truncatedData }
        var entries: [DanmakuMaskSegmentEntry] = []
        entries.reserveCapacity(header.segmentCount)
        var rawPairs: [(timeMs: UInt64, offset: UInt64)] = []
        rawPairs.reserveCapacity(header.segmentCount)
        for index in 0..<header.segmentCount {
            let base = 16 + index * 16
            let timeMs = readUInt64BE(data, at: base)
            let offset = readUInt64BE(data, at: base + 8)
            rawPairs.append((timeMs, offset))
        }
        for index in 0..<rawPairs.count {
            let nextOffset: UInt64? = (index + 1 < rawPairs.count) ? rawPairs[index + 1].offset : nil
            entries.append(DanmakuMaskSegmentEntry(
                index: index, startTimeMilliseconds: rawPairs[index].timeMs,
                byteOffset: rawPairs[index].offset, byteEndOffset: nextOffset))
        }
        return entries
    }

    static func gunzip(_ data: Data, maxOutputBytes: Int = 16 * 1024 * 1024) throws -> Data {
        guard !data.isEmpty else { return Data() }
        var stream = z_stream()
        let initStatus = inflateInit2_(&stream, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initStatus == Z_OK else { throw DanmakuMaskParseError.decompressionFailed }
        defer { inflateEnd(&stream) }

        var output = Data()
        output.reserveCapacity(min(maxOutputBytes, data.count * 4))
        var chunk = [UInt8](repeating: 0, count: 32_768)

        let decompressStatus: Int32 = data.withUnsafeBytes { rawIn -> Int32 in
            guard let baseIn = rawIn.bindMemory(to: Bytef.self).baseAddress else { return Z_DATA_ERROR }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: baseIn)
            stream.avail_in = uInt(data.count)

            while true {
                let status: Int32 = chunk.withUnsafeMutableBytes { rawOut in
                    guard let baseOut = rawOut.bindMemory(to: Bytef.self).baseAddress else { return Z_DATA_ERROR }
                    stream.next_out = baseOut
                    stream.avail_out = uInt(rawOut.count)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunk.count - Int(stream.avail_out)
                if produced > 0 {
                    if output.count + produced > maxOutputBytes { return Z_MEM_ERROR }
                    output.append(chunk, count: produced)
                }
                if status == Z_STREAM_END { return Z_STREAM_END }
                if status != Z_OK { return status }
                if stream.avail_in == 0 && stream.avail_out > 0 { return Z_STREAM_END }
            }
        }
        guard decompressStatus == Z_STREAM_END else { throw DanmakuMaskParseError.decompressionFailed }
        return output
    }

    static func parseSegmentFrames(_ rawSegmentData: Data, encoding: DanmakuMaskEncoding) throws -> [DanmakuMaskDecodedFrame] {
        let decompressed: Data
        if rawSegmentData.count >= 2, rawSegmentData[0] == 0x1F, rawSegmentData[1] == 0x8B {
            decompressed = try gunzip(rawSegmentData)
        } else {
            decompressed = rawSegmentData
        }

        var frames: [DanmakuMaskDecodedFrame] = []
        var offset = 0
        switch encoding {
        case .webMaskSVG:
            while offset + 12 <= decompressed.count {
                let frameLen = Int(readUInt32BE(decompressed, at: offset))
                let ptsMs = readUInt64BE(decompressed, at: offset + 4)
                guard frameLen > 0, offset + 12 + frameLen <= decompressed.count else { break }
                let payload = decompressed.subdata(in: (offset + 12)..<(offset + 12 + frameLen))
                offset += 12 + frameLen

                let svgString: String?
                if payload.starts(with: dataURIBase64Prefix) {
                    let b64Data = payload.subdata(in: dataURIBase64Prefix.count..<payload.count)
                    svgString = Data(base64Encoded: b64Data, options: .ignoreUnknownCharacters)
                        .flatMap { String(data: $0, encoding: .utf8) }
                } else {
                    svgString = String(data: payload, encoding: .utf8)
                }
                if let svgString, let parsed = DanmakuSVGMaskParser.parse(svg: svgString) {
                    frames.append(DanmakuMaskDecodedFrame(
                        ptsMilliseconds: ptsMs,
                        content: .vector(path: parsed.path, viewBox: parsed.viewBox, isFullOpaque: parsed.isFullOpaque)))
                }
            }

        case .mobMaskBitmap:
            while offset + 12 <= decompressed.count {
                let width = Int(readUInt16BE(decompressed, at: offset))
                let height = Int(readUInt16BE(decompressed, at: offset + 2))
                let ptsMs = readUInt64BE(decompressed, at: offset + 4)
                let bitBytes = (width * height + 7) / 8
                guard width > 0, height > 0, width <= 2048, height <= 2048,
                    offset + 12 + bitBytes <= decompressed.count else { break }
                let packed = decompressed.subdata(in: (offset + 12)..<(offset + 12 + bitBytes))
                offset += 12 + bitBytes

                let pixelCount = width * height
                var rgbaBytes = [UInt8](repeating: 0, count: pixelCount * 4)
                var hasOcclusion = false
                for p in 0..<pixelCount {
                    let byteVal = packed[p >> 3]
                    let bit = (byteVal >> (7 - (p & 7))) & 1
                    if bit != 0 {
                        hasOcclusion = true
                    } else {
                        rgbaBytes[p * 4 + 3] = 255
                    }
                }
                let isFullOpaque = !hasOcclusion
                let image: CGImage? = CGDataProvider(data: Data(rgbaBytes) as CFData).flatMap { provider in
                    CGImage(
                        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGBitmapInfo(
                            rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                        provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
                }
                if let image {
                    frames.append(DanmakuMaskDecodedFrame(
                        ptsMilliseconds: ptsMs,
                        content: .bitmap(
                            image: image, size: CGSize(width: width, height: height), isFullOpaque: isFullOpaque)))
                }
            }
        }
        return frames
    }

    private static func readUInt16BE(_ data: Data, at index: Int) -> UInt16 {
        (UInt16(data[index]) << 8) | UInt16(data[index + 1])
    }

    private static func readUInt32BE(_ data: Data, at index: Int) -> UInt32 {
        (UInt32(data[index]) << 24) | (UInt32(data[index + 1]) << 16)
            | (UInt32(data[index + 2]) << 8) | UInt32(data[index + 3])
    }

    private static func readUInt64BE(_ data: Data, at index: Int) -> UInt64 {
        var result: UInt64 = 0
        for shift in 0..<8 {
            result = (result << 8) | UInt64(data[index + shift])
        }
        return result
    }
}

// MARK: - Streaming HTTP Range Loader & LRU Segment Cache

@MainActor final class DanmakuSmartMaskStreamLoader {
    private static let maximumCachedSegments = 4
    private static let initialHeaderProbeBytes: UInt64 = 4096
    private static let prefetchLeadMilliseconds: UInt64 = 3000

    private(set) var maskURL: URL?
    private(set) var header: DanmakuMaskFileHeader?
    private(set) var segments: [DanmakuMaskSegmentEntry] = []
    private var decodedSegments: [Int: [DanmakuMaskDecodedFrame]] = [:]
    private var segmentLRUOrder: [Int] = []
    private var inFlightSegmentIndices: Set<Int> = []
    private var headerTask: Task<Void, Never>?
    private var segmentTasks: [Int: Task<Void, Never>] = [:]
    private(set) var hasFailedPermanently = false
    private var loadGeneration = 0

    var rangeDataFetcher: ((URL, ClosedRange<UInt64>?) async throws -> Data)?
    var onDataReady: (() -> Void)?
    var onPermanentFailure: (() -> Void)?

    func configure(maskInfo: VideoPlayerDanmakuMaskInfo?) {
        let nextURL = maskInfo?.normalizedURL
        guard nextURL != maskURL else { return }
        reset()
        maskURL = nextURL
        guard let nextURL else { return }
        startHeaderLoad(url: nextURL, generation: loadGeneration)
    }

    func frame(at playbackTime: TimeInterval) -> DanmakuMaskDecodedFrame? {
        guard !hasFailedPermanently, maskURL != nil, !segments.isEmpty else { return nil }
        let targetMs = UInt64(max(0, playbackTime) * 1000)
        let segIdx = segmentIndex(for: targetMs)
        ensureSegmentLoaded(index: segIdx)

        if segIdx + 1 < segments.count {
            let nextStart = segments[segIdx + 1].startTimeMilliseconds
            if targetMs + Self.prefetchLeadMilliseconds >= nextStart {
                ensureSegmentLoaded(index: segIdx + 1)
            }
        }

        guard let frames = decodedSegments[segIdx], !frames.isEmpty else { return nil }
        touchSegmentLRU(segIdx)
        var low = 0
        var high = frames.count
        while low < high {
            let mid = (low + high) / 2
            if frames[mid].ptsMilliseconds <= targetMs { low = mid + 1 } else { high = mid }
        }
        let chosenIndex = max(0, low - 1)
        return frames[chosenIndex]
    }

    func clearCache() {
        decodedSegments.removeAll()
        segmentLRUOrder.removeAll()
    }

    func reset() {
        loadGeneration &+= 1
        headerTask?.cancel()
        headerTask = nil
        for task in segmentTasks.values { task.cancel() }
        segmentTasks.removeAll()
        inFlightSegmentIndices.removeAll()
        decodedSegments.removeAll()
        segmentLRUOrder.removeAll()
        header = nil
        segments = []
        maskURL = nil
        hasFailedPermanently = false
    }

    private func segmentIndex(for targetMs: UInt64) -> Int {
        var low = 0
        var high = segments.count
        while low < high {
            let mid = (low + high) / 2
            if segments[mid].startTimeMilliseconds <= targetMs { low = mid + 1 } else { high = mid }
        }
        return max(0, low - 1)
    }

    private func touchSegmentLRU(_ index: Int) {
        if let existingPos = segmentLRUOrder.firstIndex(of: index) {
            segmentLRUOrder.remove(at: existingPos)
        }
        segmentLRUOrder.append(index)
        while segmentLRUOrder.count > Self.maximumCachedSegments {
            let evicted = segmentLRUOrder.removeFirst()
            decodedSegments.removeValue(forKey: evicted)
        }
    }

    private func startHeaderLoad(url: URL, generation: Int) {
        let fetcher = resolvedFetcher()
        headerTask = Task { [weak self] in
            do {
                var headData = try await fetcher(url, 0...(Self.initialHeaderProbeBytes - 1))
                let parsedHeader = try DanmakuWebMaskBinaryParser.parseHeader(headData)
                if headData.count < parsedHeader.headerTotalBytes {
                    headData = try await fetcher(url, 0...UInt64(parsedHeader.headerTotalBytes - 1))
                }
                let parsedSegments = try DanmakuWebMaskBinaryParser.parseSegmentTable(headData, header: parsedHeader)
                guard let self, self.loadGeneration == generation, !Task.isCancelled else { return }
                self.header = parsedHeader
                self.segments = parsedSegments
                self.headerTask = nil
                smartMaskLogger.info(
                    "cloud mask header loaded: enc=\(parsedHeader.encoding.rawValue) segs=\(parsedSegments.count)"
                )
                self.onDataReady?()
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.loadGeneration == generation else { return }
                self.hasFailedPermanently = true
                self.headerTask = nil
                smartMaskLogger.error("cloud mask header failed: \(String(describing: error), privacy: .public)")
                self.onPermanentFailure?()
            }
        }
    }

    private func ensureSegmentLoaded(index: Int) {
        guard segments.indices.contains(index), decodedSegments[index] == nil,
            !inFlightSegmentIndices.contains(index), let url = maskURL, let header
        else { return }
        inFlightSegmentIndices.insert(index)
        let entry = segments[index]
        let generation = loadGeneration
        let fetcher = resolvedFetcher()
        let range: ClosedRange<UInt64> = entry.byteEndOffset.flatMap { endOffset in
            endOffset > entry.byteOffset ? entry.byteOffset...(endOffset - 1) : nil
        } ?? entry.byteOffset...UInt64.max

        segmentTasks[index] = Task { [weak self] in
            do {
                let rawSegment = try await fetcher(url, range)
                let frames = try await Task.detached(priority: .utility) {
                    try DanmakuWebMaskBinaryParser.parseSegmentFrames(rawSegment, encoding: header.encoding)
                }.value
                guard let self, self.loadGeneration == generation, !Task.isCancelled else { return }
                self.inFlightSegmentIndices.remove(index)
                self.segmentTasks.removeValue(forKey: index)
                self.decodedSegments[index] = frames
                self.touchSegmentLRU(index)
                self.onDataReady?()
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.loadGeneration == generation else { return }
                self.inFlightSegmentIndices.remove(index)
                self.segmentTasks.removeValue(forKey: index)
                smartMaskLogger.error(
                    "cloud mask segment \(index) failed: \(String(describing: error), privacy: .public)"
                )
            }
        }
    }

    private func resolvedFetcher() -> (URL, ClosedRange<UInt64>?) async throws -> Data {
        if let rangeDataFetcher { return rangeDataFetcher }
        return { url, range in
            var request = URLRequest(url: url)
            request.timeoutInterval = 10
            request.setValue("https://www.bilibili.com", forHTTPHeaderField: "Referer")
            request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            if let range {
                if range.upperBound == UInt64.max {
                    request.setValue("bytes=\(range.lowerBound)-", forHTTPHeaderField: "Range")
                } else {
                    request.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
                }
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw DanmakuMaskParseError.truncatedData
            }
            return data
        }
    }
}

// MARK: - On-Device Vision Person Segmentation Fallback (10Hz ANE Serial Pipeline)

@MainActor final class DanmakuVisionPersonMaskGenerator {
    private nonisolated final class SendablePixelBuffer: @unchecked Sendable {
        let buffer: CVPixelBuffer
        init(_ buffer: CVPixelBuffer) { self.buffer = buffer }
    }

    private final class VisionWorker: @unchecked Sendable {
        private let queue = DispatchQueue(label: "cc.bili.danmaku.visionMask", qos: .utility)
        private lazy var request: VNGeneratePersonSegmentationRequest = {
            let req = VNGeneratePersonSegmentationRequest()
            req.qualityLevel = .fast
            req.outputPixelFormat = kCVPixelFormatType_OneComponent8
            return req
        }()

        func perform(
            pixelBuffer: SendablePixelBuffer,
            orientation: CGImagePropertyOrientation,
            ptsMilliseconds: UInt64,
            completion: @escaping @Sendable (Result<DanmakuMaskDecodedFrame?, Error>) -> Void
        ) {
            queue.async { [self] in
                do {
                    let handler = VNImageRequestHandler(
                        cvPixelBuffer: pixelBuffer.buffer, orientation: orientation, options: [:])
                    try handler.perform([request])
                    guard let matteBuffer = (request.results?.first as? VNPixelBufferObservation)?.pixelBuffer else {
                        completion(.success(nil))
                        return
                    }
                    let frame = DanmakuVisionPersonMaskGenerator.makeMaskFrame(
                        fromMatteBuffer: matteBuffer, ptsMilliseconds: ptsMilliseconds)
                    completion(.success(frame))
                } catch {
                    completion(.failure(error))
                }
            }
        }
    }

    private static let minimumDispatchInterval: CFTimeInterval = 0.095
    private static let maxConsecutiveFailures = 5

    private let worker = VisionWorker()
    private weak var player: AVPlayer?
    private weak var observedItem: AVPlayerItem?
    private weak var ownedOutputItem: AVPlayerItem?
    private var ownedOutput: AVPlayerItemVideoOutput?
    private var orientationTask: Task<Void, Never>?
    private var videoOrientation: CGImagePropertyOrientation = .up

    private var generation = 0
    private var isInferenceInFlight = false
    private var lastDispatchHostTime: CFTimeInterval = 0
    private var lastProcessedDisplayTimeSeconds: Double?
    private var consecutiveFailureCount = 0

    private(set) var latestFrame: DanmakuMaskDecodedFrame?
    private(set) var hasFailedPermanently = false

    func attach(player: AVPlayer?) {
        guard self.player !== player else {
            refreshItemAttachmentIfNeeded()
            return
        }
        detachOwnedOutput()
        orientationTask?.cancel()
        orientationTask = nil
        observedItem = nil
        videoOrientation = .up
        latestFrame = nil
        lastProcessedDisplayTimeSeconds = nil
        consecutiveFailureCount = 0
        hasFailedPermanently = false
        generation &+= 1
        isInferenceInFlight = false
        self.player = player
        refreshItemAttachmentIfNeeded()
    }

    func pause() {
        generation &+= 1
        isInferenceInFlight = false
    }

    func reset() {
        generation &+= 1
        isInferenceInFlight = false
        orientationTask?.cancel()
        orientationTask = nil
        detachOwnedOutput()
        observedItem = nil
        player = nil
        videoOrientation = .up
        latestFrame = nil
        lastProcessedDisplayTimeSeconds = nil
        lastDispatchHostTime = 0
        consecutiveFailureCount = 0
        hasFailedPermanently = false
    }

    func requestFrameIfNeeded(
        at playbackTime: TimeInterval,
        isPlaying: Bool,
        onFrame: @escaping @MainActor (DanmakuMaskDecodedFrame) -> Void
    ) {
        guard !hasFailedPermanently, !isInferenceInFlight, let player, let item = player.currentItem,
            item.status == .readyToPlay
        else { return }
        refreshItemAttachmentIfNeeded()

        let nowHost = CACurrentMediaTime()
        if lastProcessedDisplayTimeSeconds != nil,
            nowHost - lastDispatchHostTime < Self.minimumDispatchInterval
        {
            return
        }

        guard let output = resolvedVideoOutput(for: item) else { return }
        let hostItemTime = output.itemTime(forHostTime: nowHost)
        var displayTime = CMTime.invalid
        let copiedBuffer = output.copyPixelBuffer(forItemTime: hostItemTime, itemTimeForDisplay: &displayTime)
            ?? output.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: &displayTime)
        guard let pixelBuffer = copiedBuffer else { return }

        let displaySeconds = displayTime.isValid && displayTime.seconds.isFinite ? displayTime.seconds : playbackTime
        if let lastProcessed = lastProcessedDisplayTimeSeconds, abs(displaySeconds - lastProcessed) < 0.04 {
            return
        }
        if !isPlaying, let lastProcessed = lastProcessedDisplayTimeSeconds, abs(displaySeconds - lastProcessed) < 0.04 {
            return
        }

        isInferenceInFlight = true
        lastDispatchHostTime = nowHost
        let capturedGeneration = generation
        let capturedOrientation = videoOrientation
        let ptsMs = UInt64(max(0, displaySeconds) * 1000)
        let sendableBuffer = SendablePixelBuffer(pixelBuffer)

        worker.perform(
            pixelBuffer: sendableBuffer, orientation: capturedOrientation, ptsMilliseconds: ptsMs
        ) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isInferenceInFlight = false
                guard self.generation == capturedGeneration else { return }
                switch result {
                case .success(let frame):
                    self.consecutiveFailureCount = 0
                    self.lastProcessedDisplayTimeSeconds = displaySeconds
                    if let frame {
                        self.latestFrame = frame
                        onFrame(frame)
                    }
                case .failure(let error):
                    self.consecutiveFailureCount += 1
                    if self.consecutiveFailureCount >= Self.maxConsecutiveFailures {
                        self.hasFailedPermanently = true
                        smartMaskLogger.error(
                            "local vision mask disabled after failures: \(String(describing: error), privacy: .public)"
                        )
                    }
                }
            }
        }
    }

    nonisolated static func makeMaskFrame(
        fromMatteBuffer matteBuffer: CVPixelBuffer,
        ptsMilliseconds: UInt64
    ) -> DanmakuMaskDecodedFrame? {
        guard CVPixelBufferLockBaseAddress(matteBuffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(matteBuffer, .readOnly) }

        let width = CVPixelBufferGetWidth(matteBuffer)
        let height = CVPixelBufferGetHeight(matteBuffer)
        let srcBytesPerRow = CVPixelBufferGetBytesPerRow(matteBuffer)
        guard width > 0, height > 0, srcBytesPerRow >= width,
            let baseAddress = CVPixelBufferGetBaseAddress(matteBuffer)
        else { return nil }

        let srcPtr = baseAddress.assumingMemoryBound(to: UInt8.self)
        var rgbaBytes = [UInt8](repeating: 0, count: width * height * 4)
        var occludedPixels = 0

        for y in 0..<height {
            let rowStart = y * srcBytesPerRow
            let dstRowStart = y * width * 4
            for x in 0..<width {
                let matte = srcPtr[rowStart + x]
                let alpha: UInt8
                if matte <= 64 {
                    alpha = 255
                } else if matte >= 176 {
                    alpha = 0
                    occludedPixels += 1
                } else {
                    let scaled = 255 - ((Int(matte) - 64) * 255) / 112
                    alpha = UInt8(max(0, min(255, scaled)))
                    if matte >= 120 { occludedPixels += 1 }
                }
                rgbaBytes[dstRowStart + x * 4 + 3] = alpha
            }
        }

        let occludedRatio = Double(occludedPixels) / Double(max(width * height, 1))
        let isFullOpaque = occludedRatio < 0.008
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(
            rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        guard let provider = CGDataProvider(data: Data(rgbaBytes) as CFData),
            let image = CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: colorSpace, bitmapInfo: bitmapInfo, provider: provider, decode: nil,
                shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }

        return DanmakuMaskDecodedFrame(
            ptsMilliseconds: ptsMilliseconds,
            content: .bitmap(image: image, size: CGSize(width: width, height: height), isFullOpaque: isFullOpaque))
    }

    private func refreshItemAttachmentIfNeeded() {
        let currentItem = player?.currentItem
        guard observedItem !== currentItem else { return }
        detachOwnedOutput()
        orientationTask?.cancel()
        orientationTask = nil
        observedItem = currentItem
        videoOrientation = .up
        latestFrame = nil
        lastProcessedDisplayTimeSeconds = nil
        generation &+= 1
        isInferenceInFlight = false
        guard let currentItem else { return }
        let capturedGeneration = generation
        orientationTask = Task { @MainActor [weak self] in
            let orientation = await Self.resolveOrientation(for: currentItem)
            guard let self, !Task.isCancelled, self.generation == capturedGeneration else { return }
            self.videoOrientation = orientation
        }
    }

    private func resolvedVideoOutput(for item: AVPlayerItem) -> AVPlayerItemVideoOutput? {
        if let existing = item.outputs.compactMap({ $0 as? AVPlayerItemVideoOutput }).first {
            return existing
        }
        if let ownedOutput, ownedOutputItem === item {
            return ownedOutput
        }
        detachOwnedOutput()
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        output.suppressesPlayerRendering = false
        item.add(output)
        ownedOutput = output
        ownedOutputItem = item
        return output
    }

    private func detachOwnedOutput() {
        if let ownedOutput, let ownedOutputItem {
            ownedOutputItem.remove(ownedOutput)
        }
        ownedOutput = nil
        ownedOutputItem = nil
    }

    private static func resolveOrientation(for item: AVPlayerItem) async -> CGImagePropertyOrientation {
        do {
            let tracks = try await item.asset.loadTracks(withMediaType: .video)
            guard let track = tracks.first else { return .up }
            let transform = try await track.load(.preferredTransform)
            if transform.a == 0 && transform.b == 1 && transform.c == -1 && transform.d == 0 {
                return .right
            } else if transform.a == 0 && transform.b == -1 && transform.c == 1 && transform.d == 0 {
                return .left
            } else if transform.a == -1 && transform.b == 0 && transform.c == 0 && transform.d == -1 {
                return .down
            }
            return .up
        } catch {
            return .up
        }
    }
}
