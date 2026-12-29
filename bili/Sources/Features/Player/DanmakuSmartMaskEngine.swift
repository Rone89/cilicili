import CoreGraphics
import Foundation
import OSLog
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

nonisolated struct DanmakuMaskLoadedSegment: @unchecked Sendable {
    let index: Int
    let startSeconds: TimeInterval
    let endSeconds: TimeInterval
    let frames: [DanmakuMaskDecodedFrame]
    let isAllFullOpaque: Bool
    let vectorViewBox: CGSize?
    let isBitmapSegment: Bool

    init(
        index: Int,
        startSeconds: TimeInterval,
        endSeconds: TimeInterval,
        frames: [DanmakuMaskDecodedFrame],
        isAllFullOpaque: Bool? = nil,
        vectorViewBox: CGSize? = nil,
        isBitmapSegment: Bool? = nil
    ) {
        self.index = index
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
        self.frames = frames
        self.isAllFullOpaque = isAllFullOpaque ?? frames.allSatisfy(\.isFullOpaque)
        if let vectorViewBox {
            self.vectorViewBox = vectorViewBox
        } else {
            var resolvedViewBox: CGSize?
            for frame in frames {
                if case .vector(_, let viewBox, _) = frame.content {
                    resolvedViewBox = viewBox
                    break
                }
            }
            self.vectorViewBox = resolvedViewBox
        }
        if let isBitmapSegment {
            self.isBitmapSegment = isBitmapSegment
        } else if case .bitmap = frames.first?.content {
            self.isBitmapSegment = true
        } else {
            self.isBitmapSegment = false
        }
    }
}

nonisolated enum DanmakuMaskKeyframePolicy: Sendable {
    static let earliestBeginTime: TimeInterval = 0.000_001

    struct KeyframeTiming: Equatable, Sendable {
        let beginTime: TimeInterval
        let duration: TimeInterval
        let keyTimes: [Double]
    }

    static func timing(
        startSeconds: TimeInterval,
        endSeconds: TimeInterval,
        frameTimestamps: [TimeInterval]
    ) -> KeyframeTiming? {
        let begin = max(startSeconds, earliestBeginTime)
        let duration = endSeconds - begin
        guard begin.isFinite, duration.isFinite, duration > 0, !frameTimestamps.isEmpty else {
            return nil
        }
        var keyTimes: [Double] = []
        keyTimes.reserveCapacity(frameTimestamps.count + 1)
        keyTimes.append(0.0)
        var previous = 0.0
        for ts in frameTimestamps.dropFirst() {
            let fraction = min(1.0, max(previous, (ts - begin) / duration))
            keyTimes.append(fraction)
            previous = fraction
        }
        keyTimes.append(1.0)
        return KeyframeTiming(beginTime: begin, duration: duration, keyTimes: keyTimes)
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
        let margin = 0.03 * min(viewBox.width, viewBox.height)
        var hasVertex = false
        var allVerticesOnMargin = true
        var searchRange = svg.startIndex..<svg.endIndex

        while let pathTagRange = svg.range(of: "<path", options: .caseInsensitive, range: searchRange) {
            guard let tagEnd = svg.range(of: ">", range: pathTagRange.upperBound..<svg.endIndex) else { break }
            let tagSlice = svg[pathTagRange.upperBound..<tagEnd.lowerBound]
            searchRange = tagEnd.upperBound..<svg.endIndex
            guard let dSlice = extractAttributeSlice("d", from: tagSlice) else { continue }
            let trackVertices = pathCount == 0 && !hasCurves
            let parsed = appendPathCommands(
                dSlice, into: combined, transform: groupTransform,
                trackMarginBounds: trackVertices ? (viewBox: viewBox, margin: margin) : nil,
                hasVertex: &hasVertex, allVerticesOnMargin: &allVerticesOnMargin)
            if parsed.didEmitSubpath {
                pathCount += 1
                if parsed.hasCurves { hasCurves = true }
            }
        }

        guard pathCount > 0 else { return nil }
        let bbox = combined.boundingBoxOfPath
        let isFullOpaque: Bool
        if pathCount == 1, !hasCurves, hasVertex, allVerticesOnMargin,
            bbox.width >= viewBox.width * 0.96, bbox.height >= viewBox.height * 0.96
        {
            isFullOpaque = true
        } else {
            isFullOpaque = false
        }
        return (combined, viewBox, isFullOpaque)
    }

    private static func extractViewBox(from svg: String) -> CGSize {
        if let raw = extractAttributeSlice("viewBox", from: svg[...]) {
            var nums = (0.0, 0.0, 0.0, 0.0)
            var count = 0
            var scanner = SVGPathByteScanner(slice: raw)
            while count < 4, let value = scanner.nextNumber() {
                switch count {
                case 0: nums.0 = value
                case 1: nums.1 = value
                case 2: nums.2 = value
                default: nums.3 = value
                }
                count += 1
            }
            if count == 4, scanner.nextNumber() == nil, nums.2 > 0, nums.3 > 0 {
                return CGSize(width: nums.2, height: nums.3)
            }
        }
        let width = extractAttributeSlice("width", from: svg[...]).flatMap(parseNumericLength) ?? 320
        let height = extractAttributeSlice("height", from: svg[...]).flatMap(parseNumericLength) ?? 180
        return CGSize(width: width > 0 ? width : 320, height: height > 0 ? height : 180)
    }

    private static func parseNumericLength(_ raw: Substring) -> Double? {
        var scanner = SVGPathByteScanner(slice: raw)
        return scanner.nextNumber()
    }

    private static func extractGroupTransform(from svg: String) -> CGAffineTransform {
        guard let gRange = svg.range(of: "<g", options: .caseInsensitive),
            let gEnd = svg.range(of: ">", range: gRange.upperBound..<svg.endIndex),
            let raw = extractAttributeSlice("transform", from: svg[gRange.upperBound..<gEnd.lowerBound])
        else { return .identity }

        var transform = CGAffineTransform.identity
        var cursor = raw.startIndex
        while cursor < raw.endIndex {
            if let openParen = raw[cursor...].firstIndex(of: "("),
                let closeParen = raw[openParen...].firstIndex(of: ")")
            {
                let nameSlice = trimmedASCIISlice(raw[cursor..<openParen])
                let argsRaw = raw[raw.index(after: openParen)..<closeParen]
                var scanner = SVGPathByteScanner(slice: argsRaw)
                if asciiCaseInsensitiveEquals(nameSlice, "translate"), let tx = scanner.nextNumber() {
                    let ty = scanner.nextNumber() ?? 0
                    transform = transform.translatedBy(x: tx, y: ty)
                } else if asciiCaseInsensitiveEquals(nameSlice, "scale"), let sx = scanner.nextNumber() {
                    let sy = scanner.nextNumber() ?? sx
                    transform = transform.scaledBy(x: sx, y: sy)
                }
                cursor = raw.index(after: closeParen)
            } else {
                break
            }
        }
        return transform
    }

    @inline(__always) private static func isASCIIWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    private static func trimmedASCIISlice(_ slice: Substring) -> Substring {
        var start = slice.startIndex
        var end = slice.endIndex
        while start < end, let b = slice.utf8[start] as UInt8?, isASCIIWhitespace(b) {
            start = slice.utf8.index(after: start)
        }
        while end > start {
            let prev = slice.utf8.index(before: end)
            if isASCIIWhitespace(slice.utf8[prev]) { end = prev } else { break }
        }
        return slice[start..<end]
    }

    @inline(__always) private static func asciiCaseInsensitiveEquals(
        _ slice: Substring, _ lowercaseASCII: StaticString
    ) -> Bool {
        guard slice.utf8.count == lowercaseASCII.utf8CodeUnitCount else { return false }
        return lowercaseASCII.withUTF8Buffer { target in
            var idx = 0
            for byte in slice.utf8 {
                let lowered = (byte >= 0x41 && byte <= 0x5A) ? (byte | 0x20) : byte
                if lowered != target[idx] { return false }
                idx += 1
            }
            return true
        }
    }

    private static func extractAttributeSlice(_ name: StaticString, from slice: Substring) -> Substring? {
        let utf8 = slice.utf8
        let end = utf8.endIndex
        var idx = utf8.startIndex
        while idx < end {
            while idx < end, isASCIIWhitespace(utf8[idx]) { utf8.formIndex(after: &idx) }
            let keyStart = idx
            while idx < end, utf8[idx] != 0x3D, !isASCIIWhitespace(utf8[idx]) { // '='
                utf8.formIndex(after: &idx)
            }
            let keyEnd = idx
            while idx < end, isASCIIWhitespace(utf8[idx]) { utf8.formIndex(after: &idx) }
            guard idx < end, utf8[idx] == 0x3D else {
                if idx < end { utf8.formIndex(after: &idx) }
                continue
            }
            utf8.formIndex(after: &idx)
            while idx < end, isASCIIWhitespace(utf8[idx]) { utf8.formIndex(after: &idx) }
            guard idx < end else { break }
            let quote = utf8[idx]
            let isMatch = asciiCaseInsensitiveEquals(slice[keyStart..<keyEnd], name)
            if quote == 0x22 || quote == 0x27 { // '"' or '\''
                utf8.formIndex(after: &idx)
                let valStart = idx
                while idx < end, utf8[idx] != quote { utf8.formIndex(after: &idx) }
                guard idx < end else { break }
                if isMatch { return slice[valStart..<idx] }
                utf8.formIndex(after: &idx)
            } else {
                let valStart = idx
                while idx < end, !isASCIIWhitespace(utf8[idx]) { utf8.formIndex(after: &idx) }
                if isMatch { return slice[valStart..<idx] }
            }
        }
        return nil
    }

    private struct SVGPathByteScanner {
        private static let pow10: [Double] = [
            1, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15,
        ]
        private let utf8: Substring.UTF8View
        private var index: Substring.UTF8View.Index
        private let end: Substring.UTF8View.Index

        init(slice: Substring) {
            self.utf8 = slice.utf8
            self.index = slice.utf8.startIndex
            self.end = slice.utf8.endIndex
        }

        var currentIndex: Substring.UTF8View.Index { index }

        mutating func advanceOneByteIfPossible() {
            guard index < end else { return }
            utf8.formIndex(after: &index)
        }

        mutating func skipSeparators() {
            while index < end {
                let b = utf8[index]
                if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x2C {
                    utf8.formIndex(after: &index)
                } else {
                    break
                }
            }
        }

        var isAtEnd: Bool {
            mutating get {
                skipSeparators()
                return index >= end
            }
        }

        mutating func consumeCommandIfPresent() -> UInt8? {
            skipSeparators()
            guard index < end else { return nil }
            let b = utf8[index]
            if ((b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)) && b != 0x65 && b != 0x45 {
                utf8.formIndex(after: &index)
                return b
            }
            return nil
        }

        mutating func peekIsNumber() -> Bool {
            skipSeparators()
            guard index < end else { return false }
            let b = utf8[index]
            return (b >= 0x30 && b <= 0x39) || b == 0x2B || b == 0x2D || b == 0x2E
        }

        mutating func nextNumber() -> Double? {
            skipSeparators()
            guard index < end else { return nil }
            let start = index
            var b = utf8[index]
            if ((b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)) && b != 0x65 && b != 0x45 {
                return nil
            }
            var isNegative = false
            if b == 0x2B || b == 0x2D {
                isNegative = (b == 0x2D)
                utf8.formIndex(after: &index)
            }
            var hasDot = false
            var hasDigit = false
            var mantissa: UInt64 = 0
            var significantDigits = 0
            var fracDigits = 0
            var overflowedFastPath = false
            while index < end {
                b = utf8[index]
                if b >= 0x30 && b <= 0x39 {
                    hasDigit = true
                    if !overflowedFastPath {
                        if mantissa != 0 || b != 0x30 { significantDigits += 1 }
                        if significantDigits <= 15 && fracDigits < 15 {
                            mantissa = mantissa * 10 + UInt64(b - 0x30)
                            if hasDot { fracDigits += 1 }
                        } else {
                            overflowedFastPath = true
                        }
                    }
                    utf8.formIndex(after: &index)
                } else if b == 0x2E, !hasDot {
                    hasDot = true
                    utf8.formIndex(after: &index)
                } else {
                    break
                }
            }
            var hasExponent = false
            if hasDigit, index < end, utf8[index] == 0x65 || utf8[index] == 0x45 {
                let expStart = index
                utf8.formIndex(after: &index)
                if index < end, utf8[index] == 0x2B || utf8[index] == 0x2D { utf8.formIndex(after: &index) }
                var expDigits = false
                while index < end, utf8[index] >= 0x30 && utf8[index] <= 0x39 {
                    expDigits = true
                    utf8.formIndex(after: &index)
                }
                if expDigits {
                    hasExponent = true
                } else {
                    index = expStart
                }
            }
            guard hasDigit else {
                if index == start, index < end { utf8.formIndex(after: &index) }
                return nil
            }
            if !hasExponent, !overflowedFastPath {
                let magnitude = fracDigits == 0 ? Double(mantissa) : Double(mantissa) / Self.pow10[fracDigits]
                return isNegative ? -magnitude : magnitude
            }
            return Double(String(decoding: utf8[start..<index], as: UTF8.self))
        }
    }

    private static func appendPathCommands(
        _ d: Substring, into path: CGMutablePath, transform: CGAffineTransform,
        trackMarginBounds: (viewBox: CGSize, margin: CGFloat)?,
        hasVertex: inout Bool, allVerticesOnMargin: inout Bool
    ) -> (didEmitSubpath: Bool, hasCurves: Bool) {
        var scanner = SVGPathByteScanner(slice: d)
        guard !scanner.isAtEnd else { return (false, false) }

        var current = CGPoint.zero
        var subpathStart = CGPoint.zero
        var lastCubicControl: CGPoint?
        var lastQuadControl: CGPoint?
        var activeCommand: UInt8 = 0x4D // 'M'
        var didEmit = false
        var hasCurves = false

        @inline(__always) func recordPoint(_ pt: CGPoint) {
            guard let bounds = trackMarginBounds else { return }
            hasVertex = true
            guard allVerticesOnMargin else { return }
            let transformed = pt.applying(transform)
            let onEdge = transformed.x <= bounds.margin || transformed.x >= bounds.viewBox.width - bounds.margin
                || transformed.y <= bounds.margin || transformed.y >= bounds.viewBox.height - bounds.margin
            if !onEdge { allVerticesOnMargin = false }
        }

        while !scanner.isAtEnd {
            let iterationStart = scanner.currentIndex
            if let cmd = scanner.consumeCommandIfPresent() {
                activeCommand = cmd
                if cmd == 0x5A || cmd == 0x7A { // 'Z' or 'z'
                    path.closeSubpath()
                    current = subpathStart
                    lastCubicControl = nil
                    lastQuadControl = nil
                    continue
                }
            }

            switch activeCommand {
            case 0x4D, 0x6D: // 'M', 'm'
                guard let x = scanner.nextNumber(), let y = scanner.nextNumber() else { break }
                let target = activeCommand == 0x6D ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.move(to: target, transform: transform)
                current = target
                subpathStart = target
                didEmit = true
                recordPoint(target)
                lastCubicControl = nil
                lastQuadControl = nil
                activeCommand = (activeCommand == 0x6D) ? 0x6C : 0x4C // 'l' : 'L'

            case 0x4C, 0x6C: // 'L', 'l'
                while scanner.peekIsNumber() {
                    guard let x = scanner.nextNumber(), let y = scanner.nextNumber() else { break }
                    let target = activeCommand == 0x6C ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                    path.addLine(to: target, transform: transform)
                    current = target
                    didEmit = true
                    recordPoint(target)
                }
                lastCubicControl = nil
                lastQuadControl = nil

            case 0x48, 0x68: // 'H', 'h'
                while let x = scanner.nextNumber() {
                    let targetX = activeCommand == 0x68 ? current.x + x : x
                    let target = CGPoint(x: targetX, y: current.y)
                    path.addLine(to: target, transform: transform)
                    current = target
                    didEmit = true
                    recordPoint(target)
                }
                lastCubicControl = nil
                lastQuadControl = nil

            case 0x56, 0x76: // 'V', 'v'
                while let y = scanner.nextNumber() {
                    let targetY = activeCommand == 0x76 ? current.y + y : y
                    let target = CGPoint(x: current.x, y: targetY)
                    path.addLine(to: target, transform: transform)
                    current = target
                    didEmit = true
                    recordPoint(target)
                }
                lastCubicControl = nil
                lastQuadControl = nil

            case 0x43, 0x63: // 'C', 'c'
                while scanner.peekIsNumber() {
                    guard let x1 = scanner.nextNumber(), let y1 = scanner.nextNumber(),
                        let x2 = scanner.nextNumber(), let y2 = scanner.nextNumber(),
                        let x = scanner.nextNumber(), let y = scanner.nextNumber()
                    else { break }
                    let isRel = activeCommand == 0x63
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

            case 0x53, 0x73: // 'S', 's'
                while scanner.peekIsNumber() {
                    guard let x2 = scanner.nextNumber(), let y2 = scanner.nextNumber(),
                        let x = scanner.nextNumber(), let y = scanner.nextNumber()
                    else { break }
                    let isRel = activeCommand == 0x73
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

            case 0x51, 0x71: // 'Q', 'q'
                while scanner.peekIsNumber() {
                    guard let x1 = scanner.nextNumber(), let y1 = scanner.nextNumber(),
                        let x = scanner.nextNumber(), let y = scanner.nextNumber()
                    else { break }
                    let isRel = activeCommand == 0x71
                    let c1 = isRel ? CGPoint(x: current.x + x1, y: current.y + y1) : CGPoint(x: x1, y: y1)
                    let target = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                    path.addQuadCurve(to: target, control: c1, transform: transform)
                    current = target
                    lastQuadControl = c1
                    lastCubicControl = nil
                    didEmit = true
                    hasCurves = true
                }

            case 0x54, 0x74: // 'T', 't'
                while scanner.peekIsNumber() {
                    guard let x = scanner.nextNumber(), let y = scanner.nextNumber() else { break }
                    let c1 = lastQuadControl.map {
                        CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y)
                    } ?? current
                    let target = activeCommand == 0x74 ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                    path.addQuadCurve(to: target, control: c1, transform: transform)
                    current = target
                    lastQuadControl = c1
                    lastCubicControl = nil
                    didEmit = true
                    hasCurves = true
                }

            default:
                while scanner.peekIsNumber() { _ = scanner.nextNumber() }
            }
            if scanner.currentIndex == iterationStart {
                scanner.advanceOneByteIfPossible()
            }
        }
        return (didEmit, hasCurves)
    }
}

// MARK: - Bilibili WebMask / MobMask Binary Parser

nonisolated enum DanmakuWebMaskBinaryParser {
    private static let magic: [UInt8] = [0x4D, 0x41, 0x53, 0x4B] // "MASK"
    private static let dataURIBase64Prefix: [UInt8] = Array("data:image/svg+xml;base64,".utf8)
    private static let sharedMaskGraySpace: CGColorSpace = CGColorSpaceCreateDeviceGray()
    /// 256-entry LUT expanding 1 packed 1bpp mask byte (MSB-first, bit=1 occluded -> alpha 0, bit=0 visible -> alpha 255)
    /// into 8 contiguous 8-bit alpha bytes in little-endian `UInt64` order.
    private static let bitByteToAlpha8: [UInt64] = (0..<256).map { byteVal in
        var packedAlpha: UInt64 = 0
        for bitIdx in 0..<8 {
            if ((byteVal >> (7 - bitIdx)) & 1) == 0 {
                packedAlpha |= UInt64(0xFF) << UInt64(bitIdx * 8)
            }
        }
        return packedAlpha.littleEndian
    }

    static func parseHeader(_ data: Data) throws -> DanmakuMaskFileHeader {
        guard data.count >= 16 else { throw DanmakuMaskParseError.truncatedData }
        return try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                throw DanmakuMaskParseError.truncatedData
            }
            guard base[0] == magic[0], base[1] == magic[1], base[2] == magic[2], base[3] == magic[3] else {
                throw DanmakuMaskParseError.invalidMagic
            }
            let version = readUInt32BE(base, at: 4)
            let rawEncoding = base[8]
            guard let encoding = DanmakuMaskEncoding(rawValue: rawEncoding) else {
                throw DanmakuMaskParseError.unsupportedEncoding(rawEncoding)
            }
            let segmentCount = Int(readUInt32BE(base, at: 12))
            guard segmentCount > 0, segmentCount <= 10_000 else {
                throw DanmakuMaskParseError.invalidSegmentCount
            }
            return DanmakuMaskFileHeader(version: version, encoding: encoding, segmentCount: segmentCount)
        }
    }

    static func parseSegmentTable(_ data: Data, header: DanmakuMaskFileHeader) throws -> [DanmakuMaskSegmentEntry] {
        guard data.count >= header.headerTotalBytes else { throw DanmakuMaskParseError.truncatedData }
        return data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return [] }
            let count = header.segmentCount
            var entries: [DanmakuMaskSegmentEntry] = []
            entries.reserveCapacity(count)
            for index in 0..<count {
                let offsetBase = 16 + index * 16
                let timeMs = readUInt64BE(base, at: offsetBase)
                let byteOffset = readUInt64BE(base, at: offsetBase + 8)
                let nextOffset: UInt64? = (index + 1 < count) ? readUInt64BE(base, at: offsetBase + 24) : nil
                entries.append(DanmakuMaskSegmentEntry(
                    index: index, startTimeMilliseconds: timeMs,
                    byteOffset: byteOffset, byteEndOffset: nextOffset))
            }
            return entries
        }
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
        if rawSegmentData.count >= 2, rawSegmentData[rawSegmentData.startIndex] == 0x1F,
            rawSegmentData[rawSegmentData.startIndex + 1] == 0x8B
        {
            decompressed = try gunzip(rawSegmentData)
        } else {
            decompressed = rawSegmentData
        }

        return decompressed.withUnsafeBytes { rawBuffer -> [DanmakuMaskDecodedFrame] in
            guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return [] }
            let totalCount = rawBuffer.count
            var frames: [DanmakuMaskDecodedFrame] = []
            var offset = 0

            switch encoding {
            case .webMaskSVG:
                let prefixCount = dataURIBase64Prefix.count
                while offset + 12 <= totalCount {
                    let frameLen = Int(readUInt32BE(base, at: offset))
                    let ptsMs = readUInt64BE(base, at: offset + 4)
                    let payloadStart = offset + 12
                    guard frameLen > 0, payloadStart + frameLen <= totalCount else { break }
                    offset = payloadStart + frameLen

                    let svgString: String?
                    if hasPrefix(base: base, offset: payloadStart, length: frameLen, prefix: dataURIBase64Prefix) {
                        let b64Start = payloadStart + prefixCount
                        let b64Len = frameLen - prefixCount
                        let b64View = Data(
                            bytesNoCopy: UnsafeMutableRawPointer(mutating: base.advanced(by: b64Start)),
                            count: b64Len, deallocator: .none)
                        svgString = Data(base64Encoded: b64View, options: .ignoreUnknownCharacters)
                            .flatMap { String(data: $0, encoding: .utf8) }
                    } else {
                        let rawView = Data(
                            bytesNoCopy: UnsafeMutableRawPointer(mutating: base.advanced(by: payloadStart)),
                            count: frameLen, deallocator: .none)
                        svgString = String(data: rawView, encoding: .utf8)
                    }
                    if let svgString, let parsed = DanmakuSVGMaskParser.parse(svg: svgString) {
                        frames.append(DanmakuMaskDecodedFrame(
                            ptsMilliseconds: ptsMs,
                            content: .vector(path: parsed.path, viewBox: parsed.viewBox, isFullOpaque: parsed.isFullOpaque)))
                    }
                }

            case .mobMaskBitmap:
                while offset + 12 <= totalCount {
                    let width = Int(readUInt16BE(base, at: offset))
                    let height = Int(readUInt16BE(base, at: offset + 2))
                    let ptsMs = readUInt64BE(base, at: offset + 4)
                    let pixelCount = width * height
                    let bitBytes = (pixelCount + 7) >> 3
                    let packedStart = offset + 12
                    guard width > 0, height > 0, width <= 2048, height <= 2048,
                        packedStart + bitBytes <= totalCount else { break }
                    offset = packedStart + bitBytes

                    let packedPtr = base.advanced(by: packedStart)
                    if let (image, isFullOpaque) = decodeMobMaskBitmapA8(
                        packedPtr: packedPtr, width: width, height: height, pixelCount: pixelCount)
                    {
                        frames.append(DanmakuMaskDecodedFrame(
                            ptsMilliseconds: ptsMs,
                            content: .bitmap(
                                image: image, size: CGSize(width: width, height: height), isFullOpaque: isFullOpaque)))
                    }
                }
            }
            return frames
        }
    }

    private static func decodeMobMaskBitmapA8(
        packedPtr: UnsafePointer<UInt8>, width: Int, height: Int, pixelCount: Int
    ) -> (image: CGImage, isFullOpaque: Bool)? {
        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: sharedMaskGraySpace, bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue),
            let rawDst = ctx.data
        else { return nil }

        let bytesPerRow = ctx.bytesPerRow
        var hasOcclusion = false
        if bytesPerRow == width {
            // Fast linear path: 8 pixels per LUT lookup + single 8-byte store directly into zeroed A8 bitmap buffer.
            let fullBytes = pixelCount >> 3
            for byteIdx in 0..<fullBytes {
                let byteVal = packedPtr[byteIdx]
                if byteVal == 0xFF {
                    hasOcclusion = true
                    continue // Buffer is already zero-initialized (all 8 pixels occluded -> alpha 0)
                }
                if byteVal != 0 { hasOcclusion = true }
                var packedAlpha = bitByteToAlpha8[Int(byteVal)]
                rawDst.advanced(by: byteIdx << 3).copyMemory(from: &packedAlpha, byteCount: 8)
            }
            let tailStart = fullBytes << 3
            if tailStart < pixelCount {
                let tailByte = packedPtr[fullBytes]
                let dstBytes = rawDst.assumingMemoryBound(to: UInt8.self)
                for p in tailStart..<pixelCount {
                    let bit = (tailByte >> (7 - (p & 7))) & 1
                    if bit != 0 {
                        hasOcclusion = true
                    } else {
                        dstBytes[p] = 0xFF
                    }
                }
            }
        } else {
            let dstBytes = rawDst.assumingMemoryBound(to: UInt8.self)
            for y in 0..<height {
                let rowDst = y * bytesPerRow
                let rowPixelBase = y * width
                for x in 0..<width {
                    let p = rowPixelBase + x
                    let bit = (packedPtr[p >> 3] >> (7 - (p & 7))) & 1
                    if bit != 0 {
                        hasOcclusion = true
                    } else {
                        dstBytes[rowDst + x] = 0xFF
                    }
                }
            }
        }
        guard let image = ctx.makeImage() else { return nil }
        return (image, !hasOcclusion)
    }

    @inline(__always) private static func hasPrefix(
        base: UnsafePointer<UInt8>, offset: Int, length: Int, prefix: [UInt8]
    ) -> Bool {
        let count = prefix.count
        guard length >= count else { return false }
        for i in 0..<count where base[offset + i] != prefix[i] { return false }
        return true
    }

    @inline(__always) private static func readUInt16BE(_ base: UnsafePointer<UInt8>, at index: Int) -> UInt16 {
        (UInt16(base[index]) << 8) | UInt16(base[index + 1])
    }

    @inline(__always) private static func readUInt32BE(_ base: UnsafePointer<UInt8>, at index: Int) -> UInt32 {
        (UInt32(base[index]) << 24) | (UInt32(base[index + 1]) << 16)
            | (UInt32(base[index + 2]) << 8) | UInt32(base[index + 3])
    }

    @inline(__always) private static func readUInt64BE(_ base: UnsafePointer<UInt8>, at index: Int) -> UInt64 {
        (UInt64(readUInt32BE(base, at: index)) << 32) | UInt64(readUInt32BE(base, at: index + 4))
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
    private var loadedSegments: [Int: DanmakuMaskLoadedSegment] = [:]
    private(set) var segmentsVersion: UInt64 = 0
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

    struct ActiveSegmentsSnapshot {
        let version: UInt64
        let currentFrame: DanmakuMaskDecodedFrame?
        let segments: [Int: DanmakuMaskLoadedSegment]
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

        guard let segment = loadedSegments[segIdx], !segment.frames.isEmpty else { return nil }
        touchSegmentLRU(segIdx)
        return Self.binarySearchFrame(in: segment.frames, targetMs: targetMs)
    }

    func prepareSegments(around playbackTime: TimeInterval) -> (version: UInt64, isEmpty: Bool, segIdx: Int?) {
        guard !hasFailedPermanently, maskURL != nil, !segments.isEmpty else {
            return (segmentsVersion, true, nil)
        }
        let targetMs = UInt64(max(0, playbackTime) * 1000)
        let segIdx = segmentIndex(for: targetMs)
        ensureSegmentLoaded(index: segIdx)

        if segIdx + 1 < segments.count {
            let nextStart = segments[segIdx + 1].startTimeMilliseconds
            if targetMs + Self.prefetchLeadMilliseconds >= nextStart {
                ensureSegmentLoaded(index: segIdx + 1)
            }
        }

        if loadedSegments[segIdx] != nil {
            touchSegmentLRU(segIdx)
        }
        if segIdx + 1 < segments.count, loadedSegments[segIdx + 1] != nil {
            touchSegmentLRU(segIdx + 1)
        }
        return (segmentsVersion, loadedSegments.isEmpty, segIdx)
    }

    func loadedSegmentsSnapshot(around playbackTime: TimeInterval, segIdx: Int? = nil) -> ActiveSegmentsSnapshot {
        guard !hasFailedPermanently, maskURL != nil, !segments.isEmpty, !loadedSegments.isEmpty else {
            return ActiveSegmentsSnapshot(version: segmentsVersion, currentFrame: nil, segments: [:])
        }
        let targetMs = UInt64(max(0, playbackTime) * 1000)
        let resolvedSegIdx = segIdx ?? segmentIndex(for: targetMs)
        let currentFrame = loadedSegments[resolvedSegIdx].flatMap {
            Self.binarySearchFrame(in: $0.frames, targetMs: targetMs)
        }
        return ActiveSegmentsSnapshot(
            version: segmentsVersion, currentFrame: currentFrame, segments: loadedSegments)
    }

    func activeLoadedSegments(around playbackTime: TimeInterval) -> ActiveSegmentsSnapshot {
        let prepared = prepareSegments(around: playbackTime)
        guard !prepared.isEmpty else {
            return ActiveSegmentsSnapshot(version: prepared.version, currentFrame: nil, segments: [:])
        }
        return loadedSegmentsSnapshot(around: playbackTime, segIdx: prepared.segIdx)
    }

    private static func binarySearchFrame(
        in frames: [DanmakuMaskDecodedFrame], targetMs: UInt64
    ) -> DanmakuMaskDecodedFrame? {
        guard !frames.isEmpty else { return nil }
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
        if !loadedSegments.isEmpty {
            segmentsVersion &+= 1
        }
        loadedSegments.removeAll()
        segmentLRUOrder.removeAll()
    }

    func reset() {
        loadGeneration &+= 1
        segmentsVersion &+= 1
        headerTask?.cancel()
        headerTask = nil
        for task in segmentTasks.values { task.cancel() }
        segmentTasks.removeAll()
        inFlightSegmentIndices.removeAll()
        loadedSegments.removeAll()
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
            if loadedSegments.removeValue(forKey: evicted) != nil {
                segmentsVersion &+= 1
            }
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
        guard segments.indices.contains(index), loadedSegments[index] == nil,
            !inFlightSegmentIndices.contains(index), let url = maskURL, let header
        else { return }
        inFlightSegmentIndices.insert(index)
        let entry = segments[index]
        let startSeconds = Double(entry.startTimeMilliseconds) / 1000.0
        let nextStartSeconds: TimeInterval? =
            (index + 1 < segments.count) ? Double(segments[index + 1].startTimeMilliseconds) / 1000.0 : nil
        let generation = loadGeneration
        let fetcher = resolvedFetcher()
        let range: ClosedRange<UInt64> = entry.byteEndOffset.flatMap { endOffset in
            endOffset > entry.byteOffset ? entry.byteOffset...(endOffset - 1) : nil
        } ?? entry.byteOffset...UInt64.max

        segmentTasks[index] = Task { [weak self] in
            do {
                let rawSegment = try await fetcher(url, range)
                let decodedSegment = try await Task.detached(priority: .utility) { () -> DanmakuMaskLoadedSegment in
                    let frames = try DanmakuWebMaskBinaryParser.parseSegmentFrames(
                        rawSegment, encoding: header.encoding)
                    let endSeconds =
                        nextStartSeconds ?? max((frames.last?.ptsSeconds ?? startSeconds) + 1.0, startSeconds + 1.0)
                    return DanmakuMaskLoadedSegment(
                        index: index, startSeconds: startSeconds, endSeconds: endSeconds, frames: frames)
                }.value
                guard let self, self.loadGeneration == generation, !Task.isCancelled else { return }
                self.inFlightSegmentIndices.remove(index)
                self.segmentTasks.removeValue(forKey: index)
                if !decodedSegment.frames.isEmpty {
                    self.loadedSegments[index] = decodedSegment
                    self.segmentsVersion &+= 1
                    self.touchSegmentLRU(index)
                }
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
