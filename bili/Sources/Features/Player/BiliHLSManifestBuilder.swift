import AVFoundation
import CoreGraphics
import Foundation
import OSLog

struct BiliHLSPlaybackManifest: Sendable {
    let masterPlaylistURL: URL
    let bridge: LocalHLSBridge?
    let headers: [String: String]
    let mediaTimeOffset: TimeInterval
}

enum BiliHLSManifestBuilderError: LocalizedError {
    case missingVideoURL, missingAudioURL, unsupportedCodec
    case manifestGenerationFailed(String)
    var errorDescription: String? {
        switch self {
        case .missingVideoURL: "DASH video URL is missing."
        case .missingAudioURL: "DASH audio URL is missing."
        case .unsupportedCodec: "This DASH codec is not supported by Apple's hardware decoder."
        case .manifestGenerationFailed(let message): "Failed to generate local HLS manifest: \(message)"
        }
    }
}

enum BiliHLSManifestBuilder {
    static func make(source: PlayerStreamSource, shouldValidateHardwareDecoding: Bool = true,
        includesAlternateVideoRenditions: Bool = true, onRemoteFailure: HLSRemoteFailureHandler? = nil
    ) async throws -> BiliHLSPlaybackManifest {
        if source.playbackContentMode == .audioOnly {
            return try await makeAudioOnlyManifest(
                source: source, shouldValidateHardwareDecoding: shouldValidateHardwareDecoding,
                onRemoteFailure: onRemoteFailure)
        }
        guard let videoURL = source.videoURL else {
            PlayerMetricsLog.logger.error("hlsManifestRejected reason=missingVideoURL")
            throw BiliHLSManifestBuilderError.missingVideoURL
        }
        guard let audioURL = source.audioURL else { throw BiliHLSManifestBuilderError.missingAudioURL }
        if shouldValidateHardwareDecoding { try validateHardwareDecoding(for: source) }
        let headers = source.httpHeaders
        let bridge: LocalHLSBridge
        do {
            let primaryVideoTrack = HLSBridgeTrack(url: videoURL,
                fallbackURLs: source.videoStream?.backupPlayURLs(cdnPreference: source.cdnPreference) ?? [],
                stream: source.videoStream, mediaType: .video, dynamicRange: source.dynamicRange)
            let alternateVideoTracks = includesAlternateVideoRenditions
                ? source.alternateVideoRenditions.map { rendition in
                    HLSBridgeTrack(url: rendition.videoURL,
                        fallbackURLs: rendition.videoStream.backupPlayURLs(cdnPreference: source.cdnPreference),
                        stream: rendition.videoStream, mediaType: .video, dynamicRange: rendition.dynamicRange)
                } : []
            bridge = try await LocalHLSBridge.make(videoTracks: [primaryVideoTrack] + alternateVideoTracks,
                audioTrack: HLSBridgeTrack(url: audioURL, fallbackURLs: source.audioStream?.fallbackPlayURLs(
                        cdnPreference: source.cdnPreference, selectedURL: audioURL) ?? [],
                    stream: source.audioStream, mediaType: .audio), durationHint: source.durationHint, headers: headers,
                metricsID: source.metricsID, onRemoteFailure: onRemoteFailure)
        } catch {
            PlayerMetricsLog.logger.error("hlsManifestFailed error=\(error.localizedDescription, privacy: .public)")
            throw BiliHLSManifestBuilderError.manifestGenerationFailed(error.localizedDescription)
        }
        return BiliHLSPlaybackManifest(masterPlaylistURL: bridge.masterPlaylistURL, bridge: bridge, headers: headers,
            mediaTimeOffset: bridge.mediaTimeOffset)
    }
    static func makeSynchronouslyIfCached(
        source: PlayerStreamSource, shouldValidateHardwareDecoding: Bool = true,
        includesAlternateVideoRenditions: Bool = true, onRemoteFailure: HLSRemoteFailureHandler? = nil
    ) -> BiliHLSPlaybackManifest? {
        guard source.playbackContentMode == .video,
            let videoURL = source.videoURL,
            let audioURL = source.audioURL
        else { return nil }
        if shouldValidateHardwareDecoding, (try? validateHardwareDecoding(for: source)) == nil {
            return nil
        }
        let headers = source.httpHeaders
        let primaryVideoTrack = HLSBridgeTrack(
            url: videoURL,
            fallbackURLs: source.videoStream?.backupPlayURLs(cdnPreference: source.cdnPreference) ?? [],
            stream: source.videoStream, mediaType: .video, dynamicRange: source.dynamicRange)
        let alternateVideoTracks = includesAlternateVideoRenditions
            ? source.alternateVideoRenditions.map { rendition in
                HLSBridgeTrack(
                    url: rendition.videoURL,
                    fallbackURLs: rendition.videoStream.backupPlayURLs(cdnPreference: source.cdnPreference),
                    stream: rendition.videoStream, mediaType: .video, dynamicRange: rendition.dynamicRange)
            } : []
        let audioTrack = HLSBridgeTrack(
            url: audioURL,
            fallbackURLs: source.audioStream?.fallbackPlayURLs(
                cdnPreference: source.cdnPreference, selectedURL: audioURL) ?? [],
            stream: source.audioStream, mediaType: .audio)
        guard let bridge = LocalHLSBridge.makeSynchronouslyIfCached(
            videoTracks: [primaryVideoTrack] + alternateVideoTracks,
            audioTrack: audioTrack, headers: headers, metricsID: source.metricsID,
            onRemoteFailure: onRemoteFailure)
        else { return nil }
        return BiliHLSPlaybackManifest(
            masterPlaylistURL: bridge.masterPlaylistURL, bridge: bridge, headers: headers,
            mediaTimeOffset: bridge.mediaTimeOffset)
    }
    private static func makeAudioOnlyManifest(
        source: PlayerStreamSource, shouldValidateHardwareDecoding: Bool, onRemoteFailure: HLSRemoteFailureHandler?
    ) async throws -> BiliHLSPlaybackManifest {
        guard let audioURL = source.audioURL else {
            PlayerMetricsLog.logger.error("hlsManifestRejected reason=missingAudioURL")
            throw BiliHLSManifestBuilderError.missingAudioURL
        }
        if shouldValidateHardwareDecoding { try validateHardwareDecoding(for: source) }
        guard let audioStream = source.audioStream, audioStream.segmentBase?.indexByteRange != nil else {
            throw BiliHLSManifestBuilderError.unsupportedCodec
        }
        let headers = source.httpHeaders
        do {
            let bridge = try await LocalHLSBridge.makeAudioOnly(audioTrack: HLSBridgeTrack(
                    url: audioURL, fallbackURLs: audioStream.fallbackPlayURLs(
                        cdnPreference: source.cdnPreference, selectedURL: audioURL),
                    stream: audioStream, mediaType: .audio), durationHint: source.durationHint, headers: headers,
                metricsID: source.metricsID, onRemoteFailure: onRemoteFailure)
            return BiliHLSPlaybackManifest(
                masterPlaylistURL: bridge.masterPlaylistURL, bridge: bridge, headers: headers,
                mediaTimeOffset: bridge.mediaTimeOffset)
        } catch {
            PlayerMetricsLog.logger.error(
                "hlsAudioOnlyManifestFailed error=\(error.localizedDescription, privacy: .public)")
            throw BiliHLSManifestBuilderError.manifestGenerationFailed(error.localizedDescription)
        }
    }
    nonisolated static func httpHeaders(referer: String, cookieHeader: String? = nil) -> [String: String] {
        var headers = ["User-Agent":
                "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1",
            "Referer": referer, "Origin": "https://www.bilibili.com",
            "Accept": "*/*", "Accept-Language": "zh-CN,zh;q=0.9", ]
        if let cookieHeader, !cookieHeader.isEmpty { headers["Cookie"] = cookieHeader }
        return headers
    }
    private static func validateHardwareDecoding(for source: PlayerStreamSource) throws {
        if source.playbackContentMode == .video {
            if let videoStream = source.videoStream {
                guard videoStream.isHardwareDecodingCompatibleVideo else {
                    PlayerMetricsLog.logger.error(
                        "hlsManifestRejected media=video codec=\(videoStream.codecs ?? "-", privacy: .public) codecid=\(videoStream.codecid ?? -1, privacy: .public)"
                    )
                    throw BiliHLSManifestBuilderError.unsupportedCodec
                }
            } else if source.audioURL != nil {
                PlayerMetricsLog.logger.error("hlsManifestRejected media=video codec=missing")
                throw BiliHLSManifestBuilderError.unsupportedCodec
            }
            for rendition in source.alternateVideoRenditions {
                guard rendition.videoStream.isHardwareDecodingCompatibleVideo else {
                    PlayerMetricsLog.logger.error(
                        "hlsManifestRejected media=alternateVideo codec=\(rendition.videoStream.codecs ?? "-", privacy: .public) codecid=\(rendition.videoStream.codecid ?? -1, privacy: .public)"
                    )
                    throw BiliHLSManifestBuilderError.unsupportedCodec
                }
            }
        }
        if let audioStream = source.audioStream {
            guard audioStream.isHardwareDecodingCompatibleAudio else {
                PlayerMetricsLog.logger.error(
                    "hlsManifestRejected media=audio codec=\(audioStream.codecs ?? "-", privacy: .public) codecid=\(audioStream.codecid ?? -1, privacy: .public)"
                )
                throw BiliHLSManifestBuilderError.unsupportedCodec
            }
        } else if source.audioURL != nil {
            PlayerMetricsLog.logger.error("hlsManifestRejected media=audio codec=missing")
            throw BiliHLSManifestBuilderError.missingAudioURL
        }
    }
}

struct HLSBridgeTrack: Sendable {
    nonisolated enum MediaType: String, Codable, Sendable {
        case video, audio
        nonisolated var isVideo: Bool { self == .video }
        nonisolated var logLabel: String { self == .video ? "video" : "audio" }
    }
    let url: URL
    let fallbackURLs: [URL]
    let stream: DASHStream?
    let mediaType: MediaType
    let dynamicRange: BiliVideoDynamicRange
    nonisolated init(url: URL, fallbackURLs: [URL] = [], stream: DASHStream?, mediaType: MediaType,
        dynamicRange: BiliVideoDynamicRange = .sdr) {
        self.url = url
        self.fallbackURLs = fallbackURLs.filter { $0 != url }
        self.stream = stream
        self.mediaType = mediaType
        self.dynamicRange = mediaType == .video ? dynamicRange : .sdr
    }
    nonisolated init(stream: DASHStream, mediaType: MediaType, dynamicRange: BiliVideoDynamicRange = .sdr,
        cdnPreference: PlaybackCDNPreference = .automatic) throws {
        guard let url = stream.playURL(cdnPreference: cdnPreference) else { throw PlayerEngineError.missingVideoURL }
        self.init(url: url, fallbackURLs: stream.backupPlayURLs(cdnPreference: cdnPreference), stream: stream,
            mediaType: mediaType, dynamicRange: dynamicRange)
    }
    nonisolated var cacheIdentity: String { ([url] + fallbackURLs).map(\.absoluteString).joined(separator: ",") }
    nonisolated var canonicalMediaCacheIdentity: String { VideoRangeCache.canonicalMediaIdentity(for: url) }
}

struct HLSBridgeSourceDiagnosticsSnapshot: Identifiable, Equatable, Sendable {
    let host: String
    let order: Int
    let averageMilliseconds: Int?
    let averageKilobytesPerSecond, successCount, failureCount: Int
    let isSessionAvoided: Bool
    let avoidanceReason: String?
    let avoidanceExpiresAt: Date?
    var id: String { host }
    var attemptCount: Int { successCount + failureCount }
    var failureRatePercent: Int {
        attemptCount > 0 ? Int((Double(failureCount) / Double(attemptCount) * 100).rounded()) : 0
    }
}

struct HLSBridgeSeekMap: Sendable {
    let sourceURLs: [URL]
    let initialization: HTTPByteRange
    let segments: [HLSBridgeSeekSegment]
    let includeExtraSegment: Bool
    nonisolated func alignedSeekTime(near playbackTime: TimeInterval) -> TimeInterval? {
        guard let index = segmentIndex(near: playbackTime), let segment = segments[safe: index] else { return nil }
        let offset = playbackTime - segment.startTime
        let alignmentWindow = min(max(segment.duration * 0.65, 0.8), 3.2)
        return offset.isFinite && offset >= 0 && offset <= alignmentWindow ? segment.startTime : nil
    }
    nonisolated func warmRanges(around playbackTime: TimeInterval) -> [HTTPByteRange] {
        guard let index = segmentIndex(near: playbackTime) else { return [initialization] }
        return [initialization] + segments[index..<min(segments.count, index + 1)].map(\.range)
    }
    private nonisolated func segmentIndex(near playbackTime: TimeInterval) -> Int? {
        guard playbackTime.isFinite, playbackTime >= 0, !segments.isEmpty else { return nil }
        return segments.lastIndex { $0.startTime <= playbackTime } ?? 0
    }
}

struct HLSBridgeSeekSegment: Sendable {
    let startTime, duration: TimeInterval
    let range: HTTPByteRange
}

struct SIDXParser {
    nonisolated struct Reference: Codable, Sendable {
        let range: HTTPByteRange
        let duration, startTime: TimeInterval
        let startTimeTicks: UInt64
        let timescale: UInt32
    }
    private nonisolated static let sidxMagic: UInt32 = 0x7369_6478  // "sidx"
    // Only retry malformed indexes. Keep the normal bootstrap free of additional I/O.
    nonisolated static func resolveReferences(
        from data: Data, indexRange: HTTPByteRange,
        fetch: @Sendable (HTTPByteRange) async throws -> Data
    ) async throws -> [Reference] {
        try Task.checkCancellation()
        if let references = try? parseReferences(from: data, sidxStartOffset: indexRange.start) {
            return references
        }
        let padding: Int64 = 32 * 1024
        guard indexRange.start >= 0, indexRange.endInclusive >= indexRange.start,
            indexRange.endInclusive < Int64.max - padding,
            indexRange.endInclusive - indexRange.start < 448 * 1024
        else { throw PlayerEngineError.unsupportedMedia }
        let window = HTTPByteRange(start: max(0, indexRange.start - padding),
            endInclusive: indexRange.endInclusive + padding)
        try Task.checkCancellation()
        let bytes = try await fetch(window)
        try Task.checkCancellation()
        // The window can start inside another MP4 box. Validate each candidate before use.
        let marker = Data("sidx".utf8)
        var cursor = bytes.startIndex
        for _ in 0..<16 {
            guard let match = bytes.range(of: marker, in: cursor..<bytes.endIndex) else { break }
            cursor = match.upperBound
            let start = match.lowerBound - 4
            guard start >= bytes.startIndex else { continue }
            let absolute = window.start + Int64(start - bytes.startIndex)
            guard absolute <= indexRange.endInclusive + padding else { break }
            if let references = try? parseReferences(from: bytes[start...], sidxStartOffset: absolute) {
                return references
            }
        }
        throw PlayerEngineError.unsupportedMedia
    }
    nonisolated static func parseReferences(from data: Data, sidxStartOffset: Int64) throws -> [Reference] {
        try data.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            let count = bytes.count
            guard count >= 12 else { throw PlayerEngineError.unsupportedMedia }
            var offset = 0
            if readUInt32(bytes, offset: 4) != sidxMagic {
                while offset + 8 <= count {
                    let size = Int(readUInt32(bytes, offset: offset))
                    guard size >= 8, offset + size <= count else { break }
                    if readUInt32(bytes, offset: offset + 4) == sidxMagic { break }
                    offset += size
                }
            }
            guard offset + 12 <= count, readUInt32(bytes, offset: offset + 4) == sidxMagic
            else { throw PlayerEngineError.unsupportedMedia }
            let boxSize = Int64(readUInt32(bytes, offset: offset))
            let version = bytes[offset + 8]
            guard version <= 1, boxSize >= 32, boxSize <= count - offset else {
                throw PlayerEngineError.unsupportedMedia
            }
            var cursor = offset + 12
            guard cursor + 8 <= count else { throw PlayerEngineError.unsupportedMedia }
            cursor += 4
            let timescaleValue = readUInt32(bytes, offset: cursor)
            let timescale = Double(timescaleValue)
            cursor += 4
            guard timescale > 0 else { throw PlayerEngineError.unsupportedMedia }
            let firstOffset: Int64
            let earliestPresentationTime: UInt64
            if version == 0 {
                guard cursor + 8 <= count else { throw PlayerEngineError.unsupportedMedia }
                earliestPresentationTime = UInt64(readUInt32(bytes, offset: cursor))
                firstOffset = Int64(readUInt32(bytes, offset: cursor + 4))
                cursor += 8
            } else {
                guard cursor + 16 <= count else { throw PlayerEngineError.unsupportedMedia }
                earliestPresentationTime = readUInt64(bytes, offset: cursor)
                guard let value = Int64(exactly: readUInt64(bytes, offset: cursor + 8)) else {
                    throw PlayerEngineError.unsupportedMedia
                }
                firstOffset = value
                cursor += 16
            }
            guard cursor + 4 <= count else { throw PlayerEngineError.unsupportedMedia }
            let referenceCount = Int(readUInt16(bytes, offset: cursor + 2))
            cursor += 4
            let boxEnd = Int64(offset) + boxSize
            guard referenceCount > 0, cursor + referenceCount * 12 == boxEnd,
                sidxStartOffset >= 0, sidxStartOffset <= Int64.max - boxEnd - firstOffset
            else { throw PlayerEngineError.unsupportedMedia }
            var mediaOffset = sidxStartOffset + boxEnd + firstOffset
            var presentationTime = TimeInterval(earliestPresentationTime) / timescale
            var elapsedTicks: UInt64 = 0
            var references = [Reference]()
            references.reserveCapacity(referenceCount)
            for _ in 0..<referenceCount {
                let typeAndSize = readUInt32(bytes, offset: cursor)
                let durationTicks = readUInt32(bytes, offset: cursor + 4)
                cursor += 12
                let isSubsegment = (typeAndSize & 0x8000_0000) != 0
                let size = Int64(typeAndSize & 0x7fff_ffff)
                guard !isSubsegment, size > 0, mediaOffset <= Int64.max - size,
                    earliestPresentationTime <= UInt64.max - elapsedTicks
                else { throw PlayerEngineError.unsupportedMedia }
                let duration = TimeInterval(durationTicks) / timescale
                references.append(Reference(
                        range: HTTPByteRange(start: mediaOffset, endInclusive: mediaOffset + size - 1),
                        duration: duration, startTime: presentationTime,
                        startTimeTicks: earliestPresentationTime + elapsedTicks, timescale: timescaleValue))
                mediaOffset += size
                elapsedTicks += UInt64(durationTicks)
                presentationTime += duration
            }
            return references
        }
    }
    @inline(__always) private nonisolated static func readUInt16(_ bytes: UnsafeBufferPointer<UInt8>, offset: Int) -> UInt16 {
        (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
    }
    @inline(__always) private nonisolated static func readUInt32(_ bytes: UnsafeBufferPointer<UInt8>, offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16) | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }
    @inline(__always) private nonisolated static func readUInt64(_ bytes: UnsafeBufferPointer<UInt8>, offset: Int) -> UInt64 {
        (UInt64(readUInt32(bytes, offset: offset)) << 32) | UInt64(readUInt32(bytes, offset: offset + 4))
    }
}
