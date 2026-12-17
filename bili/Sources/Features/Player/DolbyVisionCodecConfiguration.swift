import Foundation

nonisolated struct DolbyVisionInitializationNormalization: Equatable, Sendable {
    let data: Data?
    let originalSampleEntryType, hlsSampleEntryType, hlsBaseLayerCodec: String?
    nonisolated var didRewriteSampleEntry: Bool {
        guard let originalSampleEntryType, let hlsSampleEntryType else { return false }
        return originalSampleEntryType != hlsSampleEntryType
    }
}

nonisolated struct VideoColorInformation: Codable, Equatable, Sendable {
    let colorType: String
    let colorPrimaries, transferCharacteristics, matrixCoefficients: Int
    let fullRangeFlag: Bool?
    nonisolated var hlsVideoRangeAttribute: String? {
        switch transferCharacteristics {
        case 16: "PQ"
        case 18: "HLG"
        default: nil
        }
    }
    nonisolated var diagnosticSummary: String {
        var parts = [colorType, "primaries=\(colorPrimaries)", "transfer=\(transferCharacteristics)",
            "matrix=\(matrixCoefficients)", ]
        if let fullRangeFlag { parts.append(fullRangeFlag ? "full" : "limited") }
        return parts.joined(separator: " ")
    }
}

nonisolated struct DolbyVisionCodecConfiguration: Codable, Equatable, Sendable {
    let boxType: String
    let profile, level: Int
    let rpuPresent, enhancementLayerPresent, baseLayerPresent: Bool
    let baseLayerSignalCompatibilityID: Int
    nonisolated static func parse(from initializationData: Data?) -> DolbyVisionCodecConfiguration? {
        guard let initializationData, initializationData.count >= 12 else { return nil }
        let bytes = [UInt8](initializationData)
        for offset in 0...(bytes.count - 12) {
            guard let boxType = dolbyVisionBoxType(in: bytes, at: offset + 4),
                let payloadRange = payloadRange(in: bytes, boxOffset: offset),
                let configuration = parseRecord(Array(bytes[payloadRange]), boxType: boxType) else { continue }
            return configuration
        }
        return nil
    }
    nonisolated var decoderCodecString: String { "\(codecPrefix).\(Self.twoDigit(profile)).\(Self.twoDigit(level))" }
    nonisolated func hlsAdvertisedCodec(baseLayerCodec: String) -> String {
        advertisesBaseLayerCodecForHLS(baseLayerCodec: baseLayerCodec)
            ? Self.hlsBaseLayerCodec(baseLayerCodec) : decoderCodecString
    }
    nonisolated func normalizedInitializationDataForHLS(_ initializationData: Data?)
        -> DolbyVisionInitializationNormalization {
        Self.normalizeInitializationData(initializationData,
            includeBaseLayerCodec: usesBaseLayerCodecForHLS, resolveHLSSampleEntryType: { hlsSampleEntryType(for: $0) },
            mutateBytes: { bytes in
                if usesBaseLayerCodecForHLS { bytes = Self.removingDolbyVisionConfigurationBoxes(from: bytes) }
                if usesHLGCompatibleBaseLayer {
                    bytes = Self.addingColorInformationIfMissing(to: bytes, transferCharacteristics: 18)
                }
            })
    }
    nonisolated static func sampleEntryType(in initializationData: Data?) -> String? {
        guard let initializationData, !initializationData.isEmpty else { return nil }
        let bytes = [UInt8](initializationData)
        return sampleEntryTypeOffset(in: bytes).flatMap { string(in: bytes, at: $0) }
    }
    nonisolated var supplementalCodecString: String {
        hlsCompatibilityBrand.map { "\(decoderCodecString)/\($0)" } ?? decoderCodecString
    }
    nonisolated static func hlsCompatibleBaseLayerCodec(from codec: String) -> String {
        hlsCompatibleHEVCCodec(from: codec, initializationData: nil)
    }
    nonisolated static func hlsCompatibleHEVCCodec(from codec: String, initializationData: Data?) -> String {
        if let codecFromInitialization = hevcCodecString(from: initializationData) { return codecFromInitialization }
        let baseLayerCodec = hlsBaseLayerCodec(codec)
        guard !baseLayerCodec.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !isDolbyVisionCodec(baseLayerCodec) else { return fallbackHLSBaseLayerCodec }
        return baseLayerCodec
    }
    nonisolated static func normalizedHEVCInitializationDataForHLS(
        _ initializationData: Data?, dynamicRange: BiliVideoDynamicRange? = nil
    ) -> DolbyVisionInitializationNormalization {
        normalizeInitializationData(initializationData,
            includeBaseLayerCodec: true, resolveHLSSampleEntryType: { hlsHEVCSampleEntryType(for: $0) },
            mutateBytes: { bytes in
                if let transferCharacteristics = hdrColorTransferCharacteristics(for: dynamicRange) {
                    bytes = addingColorInformationIfMissing(to: bytes, transferCharacteristics: transferCharacteristics)
                }
            })
    }
    private nonisolated static func normalizeInitializationData(
        _ initializationData: Data?, includeBaseLayerCodec: Bool,
        resolveHLSSampleEntryType: (String) -> String?, mutateBytes: (inout [UInt8]) -> Void
    ) -> DolbyVisionInitializationNormalization {
        guard let initializationData, !initializationData.isEmpty else {
            return DolbyVisionInitializationNormalization(
                data: initializationData, originalSampleEntryType: nil, hlsSampleEntryType: nil, hlsBaseLayerCodec: nil)
        }
        let hlsBaseLayerCodec = includeBaseLayerCodec ? hevcCodecString(from: initializationData) : nil
        var bytes = [UInt8](initializationData)
        guard let sampleEntryTypeOffset = sampleEntryTypeOffset(in: bytes),
            let originalType = string(in: bytes, at: sampleEntryTypeOffset),
            let hlsType = resolveHLSSampleEntryType(originalType) else {
            return DolbyVisionInitializationNormalization(
                data: initializationData, originalSampleEntryType: sampleEntryType(in: initializationData),
                hlsSampleEntryType: nil, hlsBaseLayerCodec: hlsBaseLayerCodec)
        }
        if hlsType != originalType {
            bytes.replaceSubrange(sampleEntryTypeOffset..<(sampleEntryTypeOffset + 4), with: Array(hlsType.utf8))
        }
        mutateBytes(&bytes)
        return DolbyVisionInitializationNormalization(
            data: Data(bytes), originalSampleEntryType: originalType, hlsSampleEntryType: hlsType,
            hlsBaseLayerCodec: hlsBaseLayerCodec)
    }
    nonisolated static func hdrColorTransferCharacteristics(for dynamicRange: BiliVideoDynamicRange?) -> UInt16? {
        switch dynamicRange {
        case .hdr10: 16
        case .hlg: 18
        default: nil
        }
    }
    nonisolated static func hevcCodecString(from initializationData: Data?) -> String? {
        guard let initializationData, !initializationData.isEmpty else { return nil }
        let bytes = [UInt8](initializationData)
        guard let payload = hevcConfigurationPayload(in: bytes), payload.count >= 13, payload[0] == 1 else {
            return nil
        }
        let profileByte = payload[1]
        let profileSpace = Int(profileByte >> 6)
        let tierFlag = (profileByte & 0x20) != 0
        let profileIDC = Int(profileByte & 0x1f)
        let compatibilityFlags = hlsProfileCompatibilityFlags(fromHEVCRecordFlags: readUInt32(in: payload, at: 2))
        let levelIDC = Int(payload[12])
        guard profileIDC > 0, levelIDC > 0 else { return nil }
        let profileSpacePrefix = ["", "A", "B", "C"][min(max(profileSpace, 0), 3)]
        var constraintBytes = Array(payload[6..<12])
        while constraintBytes.last == 0 { constraintBytes.removeLast() }
        let components = [
                "hvc1", "\(profileSpacePrefix)\(profileIDC)", String(compatibilityFlags, radix: 16, uppercase: true),
                "\(tierFlag ? "H" : "L")\(levelIDC)", ] + constraintBytes.map { String(format: "%02X", $0) }
        return components.joined(separator: ".")
    }
    nonisolated static func videoColorInformation(from initializationData: Data?) -> VideoColorInformation? {
        guard let initializationData, initializationData.count >= 18 else { return nil }
        let bytes = [UInt8](initializationData)
        for offset in 0...(bytes.count - 12) {
            guard string(in: bytes, at: offset + 4) == "colr",
                let payloadRange = payloadRange(in: bytes, boxOffset: offset),
                let information = videoColorInformation(in: bytes, payloadRange: payloadRange) else { continue }
            return information
        }
        return nil
    }
    nonisolated var usesBaseLayerCodecForHLS: Bool {
        profile == 8 || (profile == 10 && baseLayerSignalCompatibilityID != 0)
    }
    nonisolated func advertisesBaseLayerCodecForHLS(baseLayerCodec: String) -> Bool {
        usesBaseLayerCodecForHLS && !Self.isDolbyVisionCodec(baseLayerCodec)
    }
    nonisolated var hlsVideoRangeAttribute: String { baseLayerSignalCompatibilityID == 4 ? "HLG" : "PQ" }
    nonisolated private var codecPrefix: String { boxType == "dvwC" ? "dav1" : "dvh1" }
    nonisolated private static let fallbackHLSBaseLayerCodec = "hvc1.1.6.L120.B0"
    nonisolated private var usesHLGCompatibleBaseLayer: Bool { profile == 8 && baseLayerSignalCompatibilityID == 4 }
    nonisolated private static func hlsBaseLayerCodec(_ codec: String) -> String {
        let trimmed = codec.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return codec }
        let lowercased = trimmed.lowercased()
        guard lowercased == "hev1" || lowercased.hasPrefix("hev1.") else { return trimmed }
        return "hvc1" + trimmed.dropFirst(4)
    }
    nonisolated private static func isDolbyVisionCodec(_ codec: String) -> Bool {
        let lowercased = codec.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lowercased == "dvh1" || lowercased == "dvhe" || lowercased.hasPrefix("dvh1.")
            || lowercased.hasPrefix("dvhe.")
    }
    nonisolated private func hlsSampleEntryType(for originalType: String) -> String? {
        Self.hlsHEVCSampleEntryType(for: originalType) == nil ? nil : (usesBaseLayerCodecForHLS ? "hvc1" : "dvh1")
    }
    nonisolated private static func hlsHEVCSampleEntryType(for originalType: String) -> String? {
        switch originalType {
        case "hev1", "hvc1", "dvhe", "dvh1": "hvc1"
        default: nil
        }
    }
    nonisolated private var hlsCompatibilityBrand: String? {
        switch baseLayerSignalCompatibilityID {
        case 1: "db1p"
        case 2: "db2g"
        case 4: "db4h"
        default: nil
        }
    }
    nonisolated private static func parseRecord(_ payload: [UInt8], boxType: String) -> DolbyVisionCodecConfiguration? {
        guard payload.count >= 4 else { return nil }
        let profile = Int(payload[2] >> 1)
        let level = Int(((payload[2] & 0x01) << 5) | (payload[3] >> 3))
        guard profile > 0, level > 0 else { return nil }
        return DolbyVisionCodecConfiguration(
            boxType: boxType, profile: profile, level: level, rpuPresent: (payload[3] & 0x04) != 0,
            enhancementLayerPresent: (payload[3] & 0x02) != 0, baseLayerPresent: (payload[3] & 0x01) != 0,
            baseLayerSignalCompatibilityID: payload.count >= 5 ? Int(payload[4] >> 4) : 0)
    }
    nonisolated private static func dolbyVisionBoxType(in bytes: [UInt8], at offset: Int) -> String? {
        guard let type = string(in: bytes, at: offset) else { return nil }
        return type == "dvcC" || type == "dvvC" || type == "dvwC" ? type : nil
    }
    nonisolated private static func removingDolbyVisionConfigurationBoxes(from bytes: [UInt8]) -> [UInt8] {
        guard let result = rewriteBoxes(in: bytes, range: 0..<bytes.count, stopsAfterFirstSampleEntryChange: false,
                shouldRemoveBox: { dolbyVisionBoxType(in: bytes, at: $0 + 4) != nil },
                rewriteVisualSampleEntryChildren: { childRange in
                    rewriteBoxes(in: bytes, range: childRange, stopsAfterFirstSampleEntryChange: false,
                        shouldRemoveBox: { dolbyVisionBoxType(in: bytes, at: $0 + 4) != nil },
                        rewriteVisualSampleEntryChildren: nil)
                }), result.changed else { return bytes }
        return result.bytes
    }
    nonisolated private static func addingColorInformationIfMissing(to bytes: [UInt8], transferCharacteristics: UInt16
    ) -> [UInt8] {
        guard videoColorInformation(from: Data(bytes)) == nil, let result = rewriteBoxes(
                in: bytes, range: 0..<bytes.count, stopsAfterFirstSampleEntryChange: true,
                shouldRemoveBox: { _ in false }, rewriteVisualSampleEntryChildren: { childRange in
                    guard !containsBox("colr", in: bytes, range: childRange) else { return nil }
                    return (Array(bytes[childRange])
                        + colorInformationBox(transferCharacteristics: transferCharacteristics), true)
                }), result.changed else { return bytes }
        return result.bytes
    }
    nonisolated private static func rewriteBoxes(
        in bytes: [UInt8], range: Range<Int>, stopsAfterFirstSampleEntryChange: Bool, shouldRemoveBox: (Int) -> Bool,
        rewriteVisualSampleEntryChildren: ((Range<Int>) -> (bytes: [UInt8], changed: Bool)?)?
    ) -> (bytes: [UInt8], changed: Bool)? {
        var output = [UInt8]()
        var changed = false
        var offset = range.lowerBound
        while offset < range.upperBound {
            guard let box = boxInfo(in: bytes, at: offset, upperBound: range.upperBound) else { return nil }
            if shouldRemoveBox(offset) {
                changed = true
                offset = box.boxRange.upperBound
                continue
            }
            if box.type == "stsd", let rewriteVisualSampleEntryChildren {
                guard let rebuilt = rewriteSTSD(in: bytes, payloadRange: box.payloadRange,
                        stopsAfterFirstChange: stopsAfterFirstSampleEntryChange,
                        rewriteVisualSampleEntryChildren: rewriteVisualSampleEntryChildren) else { return nil }
                output += makeBox(box.type, payload: rebuilt.bytes)
                changed = changed || rebuilt.changed
            } else if isContainerBox(box.type) {
                guard let rebuilt = rewriteBoxes(in: bytes, range: box.payloadRange,
                        stopsAfterFirstSampleEntryChange: stopsAfterFirstSampleEntryChange,
                        shouldRemoveBox: shouldRemoveBox,
                        rewriteVisualSampleEntryChildren: rewriteVisualSampleEntryChildren) else { return nil }
                output += makeBox(box.type, payload: rebuilt.bytes)
                changed = changed || rebuilt.changed
            } else { output += Array(bytes[box.boxRange]) }
            offset = box.boxRange.upperBound
        }
        return (output, changed)
    }
    nonisolated private static func rewriteSTSD(
        in bytes: [UInt8], payloadRange: Range<Int>, stopsAfterFirstChange: Bool,
        rewriteVisualSampleEntryChildren: (Range<Int>) -> (bytes: [UInt8], changed: Bool)?
    ) -> (bytes: [UInt8], changed: Bool)? {
        guard payloadRange.lowerBound + 8 <= payloadRange.upperBound else { return nil }
        var output = Array(bytes[payloadRange.lowerBound..<(payloadRange.lowerBound + 8)])
        let entryCount = readUInt32(in: bytes, at: payloadRange.lowerBound + 4)
        var changed = false
        var entryOffset = payloadRange.lowerBound + 8
        for _ in 0..<entryCount {
            guard let entry = boxInfo(in: bytes, at: entryOffset, upperBound: payloadRange.upperBound) else {
                return nil
            }
            let fixedHeaderEnd = entry.payloadRange.lowerBound + 78
            if !(stopsAfterFirstChange && changed), isVisualSampleEntry(entry.type),
                fixedHeaderEnd <= entry.payloadRange.upperBound,
                let rebuilt = rewriteVisualSampleEntryChildren(fixedHeaderEnd..<entry.payloadRange.upperBound) {
                let payload = Array(bytes[entry.payloadRange.lowerBound..<fixedHeaderEnd]) + rebuilt.bytes
                output += makeBox(entry.type, payload: payload)
                changed = changed || rebuilt.changed
            } else { output += Array(bytes[entry.boxRange]) }
            entryOffset = entry.boxRange.upperBound
        }
        return entryOffset == payloadRange.upperBound ? (output, changed) : nil
    }
    nonisolated private static func hevcConfigurationPayload(in bytes: [UInt8]) -> [UInt8]? {
        guard bytes.count >= 12 else { return nil }
        for offset in 0...(bytes.count - 12) {
            if string(in: bytes, at: offset + 4) == "hvcC", let range = payloadRange(in: bytes, boxOffset: offset) {
                return Array(bytes[range])
            }
        }
        return nil
    }
    nonisolated private static func videoColorInformation(in bytes: [UInt8], payloadRange: Range<Int>
    ) -> VideoColorInformation? {
        guard payloadRange.lowerBound + 10 <= payloadRange.upperBound,
            let colorType = string(in: bytes, at: payloadRange.lowerBound), colorType == "nclx" || colorType == "nclc"
        else { return nil }
        let valuesOffset = payloadRange.lowerBound + 4
        let fullRangeFlag: Bool?
        if colorType == "nclx" {
            guard valuesOffset + 7 <= payloadRange.upperBound else { return nil }
            fullRangeFlag = (bytes[valuesOffset + 6] & 0x80) != 0
        } else { fullRangeFlag = nil }
        return VideoColorInformation(colorType: colorType, colorPrimaries: Int(readUInt16(in: bytes, at: valuesOffset)),
            transferCharacteristics: Int(readUInt16(in: bytes, at: valuesOffset + 2)),
            matrixCoefficients: Int(readUInt16(in: bytes, at: valuesOffset + 4)), fullRangeFlag: fullRangeFlag)
    }
    nonisolated private static func sampleEntryTypeOffset(in bytes: [UInt8], range: Range<Int>? = nil) -> Int? {
        let resolvedRange = range ?? (0..<bytes.count)
        var offset = resolvedRange.lowerBound
        while offset + 8 <= resolvedRange.upperBound {
            guard let box = boxInfo(in: bytes, at: offset, upperBound: resolvedRange.upperBound) else { return nil }
            if box.type == "stsd" {
                guard box.payloadRange.lowerBound + 16 <= box.payloadRange.upperBound,
                    readUInt32(in: bytes, at: box.payloadRange.lowerBound + 4) > 0 else { return nil }
                let entryOffset = box.payloadRange.lowerBound + 8
                let entrySize = Int(readUInt32(in: bytes, at: entryOffset))
                return entrySize >= 8 && entryOffset + entrySize <= box.payloadRange.upperBound ? entryOffset + 4 : nil
            }
            if isContainerBox(box.type), let nested = sampleEntryTypeOffset(in: bytes, range: box.payloadRange) {
                return nested
            }
            offset = box.boxRange.upperBound
        }
        return nil
    }
    nonisolated private static func payloadRange(in bytes: [UInt8], boxOffset: Int) -> Range<Int>? {
        boxInfo(in: bytes, at: boxOffset, upperBound: bytes.count)?.payloadRange
    }
    nonisolated private static func boxInfo(in bytes: [UInt8], at boxOffset: Int, upperBound: Int) -> (
        type: String, payloadRange: Range<Int>, boxRange: Range<Int>)? {
        guard boxOffset >= 0, upperBound <= bytes.count, boxOffset + 8 <= upperBound else { return nil }
        let size32 = readUInt32(in: bytes, at: boxOffset)
        let headerSize, boxSize: Int
        if size32 == 1 {
            guard boxOffset + 16 <= bytes.count, let largeSize = Int(exactly: readUInt64(in: bytes, at: boxOffset + 8))
            else { return nil }
            headerSize = 16
            boxSize = largeSize
        } else if size32 == 0 {
            headerSize = 8
            boxSize = bytes.count - boxOffset
        } else {
            headerSize = 8
            boxSize = Int(size32)
        }
        guard boxSize >= headerSize, boxOffset + boxSize <= upperBound, let type = string(in: bytes, at: boxOffset + 4)
        else { return nil }
        return (type, (boxOffset + headerSize)..<(boxOffset + boxSize), boxOffset..<(boxOffset + boxSize))
    }
    nonisolated private static func isContainerBox(_ type: String) -> Bool {
        switch type {
        case "moov", "trak", "mdia", "minf", "stbl": true
        default: false
        }
    }
    nonisolated private static func isVisualSampleEntry(_ type: String) -> Bool {
        switch type {
        case "avc1", "avc3", "hvc1", "hev1", "dvh1", "dvhe": true
        default: false
        }
    }
    nonisolated private static func containsBox(_ type: String, in bytes: [UInt8], range: Range<Int>) -> Bool {
        var offset = range.lowerBound
        while offset + 8 <= range.upperBound {
            guard let box = boxInfo(in: bytes, at: offset, upperBound: range.upperBound) else { return false }
            if box.type == type { return true }
            offset = box.boxRange.upperBound
        }
        return false
    }
    nonisolated private static func colorInformationBox(transferCharacteristics: UInt16) -> [UInt8] {
        makeBox("colr",
            payload: Array("nclx".utf8) + uint16Bytes(9) + uint16Bytes(transferCharacteristics) + uint16Bytes(9) + [0])
    }
    nonisolated private static func makeBox(_ type: String, payload: [UInt8]) -> [UInt8] {
        let size = UInt32(payload.count + 8)
        return [UInt8((size >> 24) & 0xff), UInt8((size >> 16) & 0xff), UInt8((size >> 8) & 0xff), UInt8(size & 0xff)]
            + Array(type.utf8) + payload
    }
    nonisolated private static func uint16Bytes(_ value: UInt16) -> [UInt8] {
        [UInt8((value >> 8) & 0xff), UInt8(value & 0xff)]
    }
    nonisolated private static func string(in bytes: [UInt8], at offset: Int) -> String? {
        offset >= 0 && offset + 4 <= bytes.count ? String(bytes: bytes[offset..<(offset + 4)], encoding: .ascii) : nil
    }
    nonisolated private static func readUInt32(in bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16 | UInt32(bytes[offset + 2]) << 8
            | UInt32(bytes[offset + 3])
    }
    nonisolated private static func readUInt16(in bytes: [UInt8], at offset: Int) -> UInt16 {
        (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
    }
    nonisolated private static func readUInt64(in bytes: [UInt8], at offset: Int) -> UInt64 {
        bytes[offset..<(offset + 8)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }
    nonisolated private static func hlsProfileCompatibilityFlags(fromHEVCRecordFlags flags: UInt32) -> UInt32 {
        var source = flags
        var result: UInt32 = 0
        for _ in 0..<32 {
            result = (result << 1) | (source & 1)
            source >>= 1
        }
        return result
    }
    nonisolated private static func twoDigit(_ value: Int) -> String { String(format: "%02d", value) }
}

struct HLSMediaSegmentTransform: Sendable {
    let baseMediaDecodeTimeOffset: UInt64
    nonisolated func apply(to data: Data) -> Data { applyResult(to: data).data }
    nonisolated func applyResult(to data: Data) -> FMP4TimelineNormalizer.NormalizationResult {
        guard baseMediaDecodeTimeOffset > 0 else {
            return FMP4TimelineNormalizer.NormalizationResult(data: data, didNormalizeTiming: true)
        }
        return FMP4TimelineNormalizer.normalizedResult(data, subtractingBaseMediaDecodeTime: baseMediaDecodeTimeOffset)
    }
}

enum FMP4TimelineNormalizer {
    struct NormalizationResult: Sendable {
        let data: Data
        let didNormalizeTiming: Bool
    }
    private struct TFDTPatch {
        let offset: Int
        let isVersion1: Bool
        let newValue: UInt64
    }
    private nonisolated static let tfdtMagic: UInt32 = 0x7466_6474  // "tfdt"
    private nonisolated static let moofMagic: UInt32 = 0x6D6F_6F66  // "moof"
    private nonisolated static let trafMagic: UInt32 = 0x7472_6166  // "traf"
    private nonisolated static let moovMagic: UInt32 = 0x6D6F_6F76  // "moov"
    private nonisolated static let trakMagic: UInt32 = 0x7472_616B  // "trak"
    private nonisolated static let mdiaMagic: UInt32 = 0x6D64_6961  // "mdia"
    private nonisolated static let minfMagic: UInt32 = 0x6D69_6E66  // "minf"
    private nonisolated static let stblMagic: UInt32 = 0x7374_626C  // "stbl"
    private nonisolated static let edtsMagic: UInt32 = 0x6564_7473  // "edts"
    private nonisolated static let dinfMagic: UInt32 = 0x6469_6E66  // "dinf"
    private nonisolated static let mvexMagic: UInt32 = 0x6D76_6578  // "mvex"

    nonisolated static func normalized(_ data: Data, subtractingBaseMediaDecodeTime baseMediaDecodeTimeOffset: UInt64
    ) -> Data {
        normalizedResult(data, subtractingBaseMediaDecodeTime: baseMediaDecodeTimeOffset).data
    }
    nonisolated static func normalizedResult(
        _ data: Data, subtractingBaseMediaDecodeTime baseMediaDecodeTimeOffset: UInt64) -> NormalizationResult {
        guard baseMediaDecodeTimeOffset > 0, data.count >= 16 else {
            return NormalizationResult(data: data, didNormalizeTiming: baseMediaDecodeTimeOffset == 0)
        }
        var patches: [TFDTPatch] = []
        let didNormalizeTiming = data.withUnsafeBytes { rawBuffer -> Bool in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            return collectPatches(
                in: bytes, range: 0..<bytes.count, subtractingBaseMediaDecodeTime: baseMediaDecodeTimeOffset,
                patches: &patches)
        }
        guard !patches.isEmpty else {
            return NormalizationResult(data: data, didNormalizeTiming: didNormalizeTiming)
        }
        var output = data
        output.withUnsafeMutableBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            for patch in patches {
                if patch.isVersion1 {
                    writeUInt64(patch.newValue, to: bytes, offset: patch.offset)
                } else {
                    writeUInt32(UInt32(min(patch.newValue, UInt64(UInt32.max))), to: bytes, offset: patch.offset)
                }
            }
        }
        return NormalizationResult(data: output, didNormalizeTiming: didNormalizeTiming)
    }
    private nonisolated static func collectPatches(
        in bytes: UnsafeBufferPointer<UInt8>, range: Range<Int>,
        subtractingBaseMediaDecodeTime baseMediaDecodeTimeOffset: UInt64, patches: inout [TFDTPatch]
    ) -> Bool {
        var didNormalizeTiming = false
        var cursor = range.lowerBound
        while cursor + 8 <= range.upperBound {
            let boxStart = cursor
            let declaredSize = Int64(readUInt32(bytes, offset: cursor))
            let type = readUInt32(bytes, offset: cursor + 4)
            cursor += 8
            let boxEnd: Int
            if declaredSize == 1 {
                guard cursor + 8 <= range.upperBound else { return didNormalizeTiming }
                let largeSize = readUInt64(bytes, offset: cursor)
                cursor += 8
                guard largeSize >= 16, largeSize <= UInt64(range.upperBound - boxStart) else {
                    return didNormalizeTiming
                }
                boxEnd = boxStart + Int(largeSize)
            } else if declaredSize == 0 {
                boxEnd = range.upperBound
            } else {
                guard declaredSize >= 8 else { return didNormalizeTiming }
                boxEnd = boxStart + Int(declaredSize)
            }
            guard boxEnd <= range.upperBound, boxEnd > cursor else { return didNormalizeTiming }
            if type == tfdtMagic {
                if let patchResult = makeTFDTPatch(
                    in: bytes, payloadStart: cursor, boxEnd: boxEnd,
                    subtractingBaseMediaDecodeTime: baseMediaDecodeTimeOffset)
                {
                    if let patch = patchResult.patch { patches.append(patch) }
                    didNormalizeTiming = true
                }
            } else if isContainerBox(type) {
                didNormalizeTiming = collectPatches(
                    in: bytes, range: cursor..<boxEnd,
                    subtractingBaseMediaDecodeTime: baseMediaDecodeTimeOffset, patches: &patches)
                    || didNormalizeTiming
            }
            cursor = boxEnd
        }
        return didNormalizeTiming
    }
    private nonisolated static func makeTFDTPatch(
        in bytes: UnsafeBufferPointer<UInt8>, payloadStart: Int, boxEnd: Int, subtractingBaseMediaDecodeTime offset: UInt64
    ) -> (patch: TFDTPatch?, didNormalize: Bool)? {
        guard offset > 0 else { return (nil, true) }
        guard payloadStart + 8 <= boxEnd else { return nil }
        let version = bytes[payloadStart]
        let timeOffset = payloadStart + 4
        if version == 1 {
            guard timeOffset + 8 <= boxEnd else { return nil }
            let original = readUInt64(bytes, offset: timeOffset)
            let normalized = original > offset ? original - offset : 0
            let patch = normalized != original ? TFDTPatch(offset: timeOffset, isVersion1: true, newValue: normalized) : nil
            return (patch, true)
        } else {
            guard timeOffset + 4 <= boxEnd else { return nil }
            let original = UInt64(readUInt32(bytes, offset: timeOffset))
            let normalized = original > offset ? original - offset : 0
            let clamped = min(normalized, UInt64(UInt32.max))
            let patch = clamped != original ? TFDTPatch(offset: timeOffset, isVersion1: false, newValue: clamped) : nil
            return (patch, true)
        }
    }
    @inline(__always) private nonisolated static func isContainerBox(_ type: UInt32) -> Bool {
        switch type {
        case moofMagic, trafMagic, moovMagic, trakMagic, mdiaMagic, minfMagic, stblMagic, edtsMagic, dinfMagic, mvexMagic:
            true
        default:
            false
        }
    }
    @inline(__always) private nonisolated static func readUInt32(_ bytes: UnsafeBufferPointer<UInt8>, offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16) | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }
    @inline(__always) private nonisolated static func readUInt64(_ bytes: UnsafeBufferPointer<UInt8>, offset: Int) -> UInt64 {
        (UInt64(readUInt32(bytes, offset: offset)) << 32) | UInt64(readUInt32(bytes, offset: offset + 4))
    }
    @inline(__always) private nonisolated static func writeUInt32(
        _ value: UInt32, to bytes: UnsafeMutableBufferPointer<UInt8>, offset: Int
    ) {
        bytes[offset] = UInt8((value >> 24) & 0xff)
        bytes[offset + 1] = UInt8((value >> 16) & 0xff)
        bytes[offset + 2] = UInt8((value >> 8) & 0xff)
        bytes[offset + 3] = UInt8(value & 0xff)
    }
    @inline(__always) private nonisolated static func writeUInt64(
        _ value: UInt64, to bytes: UnsafeMutableBufferPointer<UInt8>, offset: Int
    ) {
        writeUInt32(UInt32((value >> 32) & 0xffff_ffff), to: bytes, offset: offset)
        writeUInt32(UInt32(value & 0xffff_ffff), to: bytes, offset: offset + 4)
    }
}

enum HLSProxyRoute: Sendable {
    case data(Data, contentType: String)
    case remoteByteRange(
        url: URL, fallbackURLs: [URL], range: HTTPByteRange, contentType: String, transform: HLSMediaSegmentTransform?,
        bandwidth: Int = 0)
}
