import CoreGraphics
import Foundation


nonisolated struct PlayURLData: Decodable, Sendable {
    let code: Int?
    let message: String?
    let durl: [PlayDURL]?
    let dash: DASHInfo?
    let quality: Int?
    let acceptQuality: [Int]?
    let acceptDescription: [String]?
    let supportFormats: [PlaySupportFormat]?
    let lastPlayTime: TimeInterval?
    let lastPlayCID: Int?
    var verifiedUnavailableAboveQuality: Int? = nil
    enum CodingKeys: String, CodingKey {
        case code, message, durl, dash, quality, acceptQuality = "accept_quality"
        case acceptDescription = "accept_description", supportFormats = "support_formats"
        case lastPlayTime = "last_play_time", lastPlayCID = "last_play_cid"
    }
    nonisolated func withVerifiedUnavailableAboveQuality(_ maxQuality: Int) -> PlayURLData {
        var copy = self
        copy.verifiedUnavailableAboveQuality =
            verifiedUnavailableAboveQuality.map { min($0, maxQuality) } ?? maxQuality
        return copy
    }
    nonisolated func mergingPlayableStreams(from other: PlayURLData) -> PlayURLData {
        var merged = PlayURLData(code: code ?? other.code, message: message ?? other.message, durl: durl ?? other.durl,
            dash: dash?.mergingStreams(from: other.dash) ?? other.dash,
            quality: durl == nil && other.durl != nil ? (other.quality ?? quality) : (quality ?? other.quality),
            acceptQuality: mergedQualities(primary: acceptQuality, secondary: other.acceptQuality),
            acceptDescription: mergedDescriptions(metadata: other),
            supportFormats: mergedSupportFormats(primary: supportFormats, secondary: other.supportFormats),
            lastPlayTime: lastPlayTime ?? other.lastPlayTime, lastPlayCID: lastPlayCID ?? other.lastPlayCID)
        let mergedHighest = merged.highestPlayableQuality
        if let ceiling = verifiedUnavailableAboveQuality ?? other.verifiedUnavailableAboveQuality,
            mergedHighest <= ceiling
        {
            merged.verifiedUnavailableAboveQuality = ceiling
        }
        return merged
    }
    nonisolated func removingHistoryMetadata() -> PlayURLData {
        PlayURLData(
            code: code, message: message, durl: durl, dash: dash, quality: quality, acceptQuality: acceptQuality,
            acceptDescription: acceptDescription, supportFormats: supportFormats, lastPlayTime: nil, lastPlayCID: nil,
            verifiedUnavailableAboveQuality: verifiedUnavailableAboveQuality)
    }
    nonisolated func resumeTime(duration: TimeInterval?,
        minimumProgress: TimeInterval = TimeInterval(LibraryStore.defaultPlaybackHistorySyncThresholdSeconds)
    ) -> TimeInterval? {
        guard let lastPlayTime, lastPlayTime > 0 else { return nil }
        let seconds = (duration.map { lastPlayTime <= $0 + 1 } == true) ? lastPlayTime : lastPlayTime / 1000
        guard seconds >= minimumProgress else { return nil }
        if let duration, duration > 0, duration - seconds <= 15 || seconds / duration >= 0.96 { return nil }
        return seconds
    }
    nonisolated var hasPlayableStreamPayload: Bool { playVariants.contains(where: \.isPlayable) }
    nonisolated var hasAnyPlayURLPayload: Bool {
        durl?.contains { $0.playURL != nil } == true
            || dash?.video?.contains { $0.playURL != nil } == true
            || dash?.audio?.contains { $0.playURL != nil } == true
    }
    nonisolated var inferredCIDFromStreamURLs: Int? {
        var candidateStrings = [String]()
        for stream in (dash?.video ?? []) + (dash?.audio ?? []) {
            if !stream.baseURL.isEmpty { candidateStrings.append(stream.baseURL) }
            if let backups = stream.backupURL { candidateStrings.append(contentsOf: backups) }
        }
        for item in durl ?? [] {
            if !item.url.isEmpty { candidateStrings.append(item.url) }
            if let backups = item.backupURL { candidateStrings.append(contentsOf: backups) }
        }
        var resolvedCIDs = Set<Int>()
        for raw in candidateStrings {
            guard let url = URL(string: raw), let cid = Self.inferredCID(fromStreamURL: url) else { continue }
            resolvedCIDs.insert(cid)
            if resolvedCIDs.count > 1 { return nil }
        }
        return resolvedCIDs.first
    }
    nonisolated static func inferredCID(fromStreamURL url: URL) -> Int? {
        let components = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard let fileName = components.last, !fileName.isEmpty else { return nil }
        if components.count >= 2 {
            let parent = components[components.count - 2]
            if parent.count >= 4, parent.allSatisfy({ $0.isASCII && $0.isNumber }),
                let cid = Int(parent), cid >= 1_000,
                fileName.hasPrefix("\(parent)-") || fileName.hasPrefix("\(parent)_")
            {
                return cid
            }
        }
        if components.count >= 3,
            components[components.count - 3] == "v1",
            components[components.count - 2] == "resource"
        {
            let digits = fileName.prefix { $0.isASCII && $0.isNumber }
            if digits.count >= 5, let cid = Int(digits), cid >= 10_000 {
                let rest = fileName.dropFirst(digits.count)
                if rest.hasPrefix("-1-") || rest.hasPrefix("_") {
                    let lower = fileName.lowercased()
                    if lower.hasSuffix(".m4s") || lower.hasSuffix(".mp4") || lower.hasSuffix(".flv") {
                        return cid
                    }
                }
            }
        }
        return nil
    }
    nonisolated var rawPlayURLSummary: String {
        let v = dash?.video ?? []
        let a = dash?.audio ?? []
        return "dashVideo=\(v.count) dolby=\(v.filter(\.isDolbyVisionVideoCodec).count)"
            + " hevc=\(v.filter(\.isHEVCVideoCodec).count) av1=\(v.filter(\.isAV1VideoCodec).count)"
            + " avc=\(v.filter(\.isAVCVideoCodec).count) dashAudio=\(a.count)"
            + " aac=\(a.filter(\.isAACAudioCodec).count)"
            + " dolbyAudio=\(a.filter(\.isDolbyCompatibleAudioCodec).count) durl=\(durl?.count ?? 0)"
    }
    nonisolated var hasNonProgressivePlayableVariant: Bool {
        playVariants.contains { $0.isPlayable && !$0.isProgressiveFastStart }
    }
    nonisolated var highestPlayableQuality: Int { playVariants.filter(\.isPlayable).map(\.quality).max() ?? 0 }
    nonisolated private static func variants(_ variants: [PlayVariant], hasPlayableQuality quality: Int) -> Bool {
        variants.contains { $0.satisfiesPreferredQuality(quality) }
    }
    nonisolated private static func variants(_ variants: [PlayVariant], hasMediaPayloadQuality quality: Int) -> Bool {
        variants.contains { $0.quality == quality && $0.videoURL != nil && ($0.audioURL != nil
            || $0.videoStream == nil) }
    }
    nonisolated func hasPlayableQuality(_ quality: Int) -> Bool {
        Self.variants(playVariants, hasPlayableQuality: quality)
    }
    nonisolated func hasMediaPayloadQuality(_ quality: Int) -> Bool {
        Self.variants(playVariants, hasMediaPayloadQuality: quality)
    }
    nonisolated func hasPlayableMediaQuality(_ quality: Int) -> Bool {
        let variants = playVariants
        return Self.variants(variants, hasPlayableQuality: quality)
            && Self.variants(variants, hasMediaPayloadQuality: quality)
    }
    nonisolated var advertisedQualities: Set<Int> {
        let explicit = explicitlyAdvertisedQualities
        return explicit.isEmpty ? Set((dash?.video ?? []).compactMap(\.id) + [quality].compactMap { $0 }) : explicit
    }
    nonisolated func hasExplicitlyUnavailableQuality(_ quality: Int) -> Bool {
        let explicit = explicitlyAdvertisedQualities
        return !explicit.isEmpty && !explicit.contains(quality)
    }
    nonisolated private var explicitlyAdvertisedQualities: Set<Int> {
        Set((acceptQuality ?? []) + (supportFormats ?? []).compactMap(\.quality))
    }
    nonisolated func targetQualityAvailabilitySummary(
        _ requestedQuality: Int, cdnPreference: PlaybackCDNPreference = .automatic) -> String {
        func qualityList(_ values: [Int]) -> String {
            var seen = Set<Int>()
            let unique = values.filter { seen.insert($0).inserted }
            return unique.isEmpty ? "-" : unique.map(String.init).joined(separator: ",")
        }
        let allVideoStreams = (dash?.video ?? []).filter { $0.id != nil }
        let visible = allVideoStreams.prefix(8).map { s in
            let codec = s.codecs?.replacingOccurrences(of: " ", with: "") ?? "-"
            let payload = s.playURL(cdnPreference: cdnPreference) == nil ? "noURL" : "url"
            let hw = s.isHardwareDecodingCompatibleVideo ? "hw" : "noHW"
            return "q\(s.id.map(String.init) ?? "-"):\(codec)@\(s.displayFrameRate ?? "?")/\(s.resolutionLabel ?? "?")/\(payload)/\(hw)"
        }
        let omitted = max(allVideoStreams.count - visible.count, 0)
        let dashSummary = visible.isEmpty ? "-" : visible.joined(separator: ",") + (omitted > 0 ? ",+\(omitted)" : "")
        let targetStreams = allVideoStreams.filter { $0.id == requestedQuality }
        let targetRates = targetStreams.compactMap { DASHStream.numericFrameRate(from: $0.frameRate) }
        let isPlayable = hasPlayableMediaQuality(requestedQuality)
        let reason =
            if isPlayable { "playable" }
            else if hasExplicitlyUnavailableQuality(requestedQuality) { "notAdvertised" }
            else if targetStreams.isEmpty { "noVideoStream" }
            else if !targetStreams.contains(where: { $0.playURL(cdnPreference: cdnPreference) != nil }) { "videoURLMissing" }
            else if targetStreams.allSatisfy({ !$0.isHardwareDecodingCompatibleVideo }) { "hardwareFiltered" }
            else if !targetRates.isEmpty && targetRates.allSatisfy({ $0 < 50 }) { "notHighFrameRate" }
            else if targetRates.isEmpty { "frameRateUnknown" }
            else if dash?.bestAudioStream?.playURL(cdnPreference: cdnPreference) == nil { "audioMissing" }
            else { "codecOrPairingFiltered" }
        let accept = qualityList(acceptQuality ?? [])
        let support = qualityList((supportFormats ?? []).compactMap(\.quality))
        return "targetAvailability target=\(requestedQuality) accept=\(accept) support=\(support) dash=\(dashSummary) playable=\(isPlayable ? "yes" : "no") reason=\(reason)"
    }
    nonisolated func shouldRefetchForPreferredQuality(_ quality: Int) -> Bool {
        let variants = playVariants
        let hasTargetMediaQuality =
            Self.variants(variants, hasPlayableQuality: quality)
            && Self.variants(variants, hasMediaPayloadQuality: quality)
        guard variants.contains(where: \.isPlayable), !hasTargetMediaQuality else { return false }
        if let verifiedCeiling = verifiedUnavailableAboveQuality, quality > verifiedCeiling {
            return false
        }
        let advertised = advertisedQualities
        return advertised.isEmpty || advertised.contains(quality)
    }
    nonisolated var playVariants: [PlayVariant] { playVariants(cdnPreference: .automatic) }
    nonisolated func playVariants(cdnPreference: PlaybackCDNPreference) -> [PlayVariant] {
        playVariants(cdnPreference: cdnPreference, codecPreference: VideoCodecPreference.stored(),
            requiresHardwareDecode: PlaybackHardwareDecodePolicy.stored(),
            prefersBackupAudioURL: PlaybackAudioURLPolicy.stored())
    }
    nonisolated func playVariants(cdnPreference: PlaybackCDNPreference, codecPreference: VideoCodecPreference,
        requiresHardwareDecode: Bool = PlaybackHardwareDecodePolicy.defaultValue,
        prefersBackupAudioURL: Bool = PlaybackAudioURLPolicy.stored()) -> [PlayVariant] {
        let bestAudio = dash?.bestAudioStream
        let bestAudioURL = bestAudio?.playURL(cdnPreference: cdnPreference, prefersBackup: prefersBackupAudioURL)
        let videosByQuality = Dictionary(grouping: dash?.video ?? [], by: { $0.id ?? 0 })
        let descriptions = descriptionsByQuality
        let supportByQuality = (supportFormats ?? []).reduce(into: [Int: PlaySupportFormat]()) { result, format in
            if let q = format.quality, result[q] == nil { result[q] = format }
        }
        var orderedQualities = [Int]()
        var seenQualities = Set<Int>()
        func appendQuality(_ q: Int?) {
            if let q, seenQualities.insert(q).inserted { orderedQualities.append(q) }
        }
        supportFormats?.forEach { appendQuality($0.quality) }
        acceptQuality?.forEach(appendQuality)
        dash?.video?.forEach { appendQuality($0.id) }
        if orderedQualities.isEmpty { appendQuality(quality) }
        var variants = [PlayVariant]()
        var presentQualities = Set<Int>()
        if let bestAudio, let audioURL = bestAudioURL {
            for q in orderedQualities {
                let support = supportByQuality[q]
                let candidates = (videosByQuality[q] ?? []).filter(\.isHardwareDecodingCompatibleVideo)
                guard let stream = DashStreamDispatcher.selectBestStream(from: candidates, preference: codecPreference),
                    let streamURL = stream.playURL(cdnPreference: cdnPreference)
                else { continue }
                let rawTitle = support?.title ?? descriptions[q]
                variants.append(
                    PlayVariant(
                        quality: q, title: rawTitle ?? BiliVideoQuality.title(for: q), videoURL: streamURL,
                            audioURL: audioURL,
                        videoStream: stream, audioStream: bestAudio, codec: stream.codecLabel ?? support?.codecLabel,
                        resolution: stream.resolutionLabel, frameRate: stream.frameRate, bandwidth: stream.bandwidth,
                        isHDR: Self.isHDR(quality: q, title: rawTitle), badge: support?.badge))
                presentQualities.insert(q)
            }
        }
        if (!requiresHardwareDecode || !variants.contains(where: \.isPlayable)), let durl, !durl.isEmpty {
            let q = quality ?? orderedQualities.first ?? 0
            let support = supportByQuality[q]
            let rawTitle = support?.title ?? descriptions[q]
            let title = rawTitle ?? BiliVideoQuality.title(for: q)
            for item in durl {
                guard let streamURL = item.playURL(cdnPreference: cdnPreference),
                    !variants.contains(where: { $0.videoURL == streamURL })
                else { continue }
                variants.append(
                    PlayVariant(
                        quality: q, title: title, videoURL: streamURL, audioURL: nil, videoStream: nil,
                            audioStream: nil,
                        codec: support?.codecLabel, resolution: nil, frameRate: nil, bandwidth: nil,
                        isHDR: Self.isHDR(quality: q, title: rawTitle), badge: support?.badge))
                presentQualities.insert(q)
            }
        }
        for q in orderedQualities where q > 0 && !presentQualities.contains(q) {
            let support = supportByQuality[q]
            let advertised = videosByQuality[q] ?? []
            let rep = DashStreamDispatcher.selectBestStream(
                from: advertised.filter { !requiresHardwareDecode || $0.isHardwareDecodingCompatibleVideo },
                preference: codecPreference)
            let rawTitle = support?.title ?? descriptions[q]
            variants.append(
                PlayVariant(
                    quality: q, title: rawTitle ?? BiliVideoQuality.title(for: q), videoURL: nil, audioURL: nil,
                    videoStream: rep, audioStream: nil, codec: rep?.codecLabel ?? support?.codecLabel,
                    resolution: rep?.resolutionLabel, frameRate: rep?.frameRate, bandwidth: rep?.bandwidth,
                    isHDR: Self.isHDR(quality: q, title: rawTitle), badge: support?.badge,
                    isAvailabilityPending: advertised.isEmpty))
        }
        return variants
    }
    nonisolated func videoListenAudioVariants(cdnPreference: PlaybackCDNPreference,
        prefersBackupAudioURL: Bool = PlaybackAudioURLPolicy.stored()) -> [VideoListenAudioVariant] {
        var seen = Set<String>()
        let preference: PlaybackCDNPreference = prefersBackupAudioURL ? .backupURL : cdnPreference
        return (dash?.audio ?? []).filter(\.isHardwareDecodingCompatibleAudio).compactMap { stream in
            guard let url = stream.playURL(cdnPreference: preference) else { return nil }
            let variant = VideoListenAudioVariant(stream: stream, url: url)
            return seen.insert(variant.id).inserted ? variant : nil
        }.sorted {
            $0.kind.sortRank != $1.kind.sortRank
                ? $0.kind.sortRank < $1.kind.sortRank : ($0.stream.bandwidth ?? 0) > ($1.stream.bandwidth ?? 0)
        }
    }
    nonisolated private static func isHDR(quality: Int, title: String?) -> Bool {
        quality == 129 || quality == 125 || quality == 126 || title?.localizedCaseInsensitiveContains("HDR") == true
            || title?.localizedCaseInsensitiveContains("Vivid") == true || title?.contains("杜比视界") == true
    }
    nonisolated private func mergedQualities(primary: [Int]?, secondary: [Int]?) -> [Int]? {
        var result = [Int]()
        for q in (secondary ?? []) + (primary ?? []) where !result.contains(q) { result.append(q) }
        return result.isEmpty ? nil : result
    }
    private var descriptionsByQuality: [Int: String] {
        // Some responses advertise the same quality more than once. Keep the first label,
        // as we do for support formats, and ignore unmatched trailing metadata.
        Dictionary(zip(acceptQuality ?? [], acceptDescription ?? []), uniquingKeysWith: { first, _ in first })
    }
    nonisolated private func mergedDescriptions(metadata: PlayURLData) -> [String]? {
        let primary = descriptionsByQuality
        let secondary = metadata.descriptionsByQuality
        guard let qualities = mergedQualities(primary: acceptQuality, secondary: metadata.acceptQuality) else {
            return acceptDescription ?? metadata.acceptDescription
        }
        return qualities.map { primary[$0] ?? secondary[$0] ?? BiliVideoQuality.title(for: $0) }
    }
    nonisolated private func mergedSupportFormats(primary: [PlaySupportFormat]?, secondary: [PlaySupportFormat]?)
        -> [PlaySupportFormat]? {
        var result = [PlaySupportFormat]()
        for f in (secondary ?? []) + (primary ?? []) {
            if let q = f.quality, !result.contains(where: { $0.quality == q }) { result.append(f) }
        }
        return result.isEmpty ? nil : result
    }
}

nonisolated enum VideoListenAudioKind: String, Hashable, Sendable {
    case lossless, dolby, aac, other
    var sortRank: Int {
        switch self {
        case .lossless: 0
        case .dolby: 1
        case .aac: 2
        case .other: 3
        }
    }
}

nonisolated struct VideoListenAudioVariant: Identifiable, Hashable, Sendable {
    let stream: DASHStream
    let url: URL
    var kind: VideoListenAudioKind {
        if stream.isLosslessAudioCodec { return .lossless }
        if stream.isDolbyCompatibleAudioCodec { return .dolby }
        return stream.isAACAudioCodec ? .aac : .other
    }
    var preferenceKey: String {
        let codec = stream.codecs?.lowercased() ?? "unknown"
        return (stream.id ?? 0) > 0 ? "stream-\(stream.id!)-\(codec)" : "codec-\(codec)"
    }
    var id: String { preferenceKey }
    var title: String {
        switch kind {
        case .lossless: stream.codecLabel ?? "无损音频"
        case .dolby: "杜比音频"
        case .aac: "AAC"
        case .other: stream.codecLabel ?? "音频"
        }
    }
    var subtitle: String { [bitrateTitle, stream.codecs].compactMap { $0?.trimmedNil }.joined(separator: " · ") }
    var systemImage: String {
        switch kind {
        case .lossless: "waveform.circle"
        case .dolby: "dot.radiowaves.left.and.right"
        case .aac: "waveform"
        case .other: "speaker.wave.2"
        }
    }
    var diagnosticSummary: String {
        [title, bitrateTitle, stream.codecs].compactMap { $0?.trimmedNil }.joined(separator: " · ")
    }
    private var bitrateTitle: String? {
        guard let bw = stream.bandwidth, bw > 0 else { return nil }
        return bw >= 1_000_000
            ? "\(BiliFormatters.fixedDecimal(Double(bw) / 1_000_000, fractionDigits: 2)) Mbps"
            : "\(Int((Double(bw) / 1_000).rounded())) kbps"
    }
}

nonisolated struct PlayVariant: Identifiable, Hashable, Sendable {
    nonisolated var id: String { "\(quality)-\(videoURL?.absoluteString ?? "locked")" }
    let quality: Int
    let title: String
    let videoURL, audioURL: URL?
    let videoStream, audioStream: DASHStream?
    let codec, resolution, frameRate: String?
    let bandwidth: Int?
    let isHDR: Bool
    let badge: String?
    let dynamicRangeOverride: BiliVideoDynamicRange?
    let isAvailabilityPending: Bool
    init(quality: Int, title: String, videoURL: URL?, audioURL: URL?, videoStream: DASHStream?,
        audioStream: DASHStream?, codec: String?, resolution: String?, frameRate: String?, bandwidth: Int?,
        isHDR: Bool, badge: String?, dynamicRangeOverride: BiliVideoDynamicRange? = nil,
        isAvailabilityPending: Bool = false) {
        self.quality = quality
        self.title = title
        self.videoURL = videoURL
        self.audioURL = audioURL
        self.videoStream = videoStream
        self.audioStream = audioStream
        self.codec = codec
        self.resolution = resolution
        self.frameRate = frameRate
        self.bandwidth = bandwidth
        self.isHDR = isHDR
        self.badge = badge
        self.dynamicRangeOverride = dynamicRangeOverride
        self.isAvailabilityPending = isAvailabilityPending
    }
    nonisolated var dynamicRange: BiliVideoDynamicRange {
        if let dynamicRangeOverride { return dynamicRangeOverride }
        if quality == 126 || title.contains("杜比视界") { return .dolbyVision }
        if title.localizedCaseInsensitiveContains("HLG") || badge?.localizedCaseInsensitiveContains("HLG") == true {
            return .hlg
        }
        return isHDR ? .hdr10 : .sdr
    }
    nonisolated var isPlayable: Bool { videoURL != nil && isDynamicRangePlaybackCompatible }
    nonisolated var isSelectableFromQualityMenu: Bool { isPlayable || isAvailabilityPending }
    nonisolated var isHardwareDecodingCompatible: Bool {
        guard isDynamicRangePlaybackCompatible, let videoStream, videoStream.isHardwareDecodingCompatibleVideo else {
            return false
        }
        if let audioStream, !audioStream.isHardwareDecodingCompatibleAudio { return false }
        return videoURL != nil
    }
    nonisolated private var isDynamicRangePlaybackCompatible: Bool {
        PlaybackCodecPolicy.canDecode(dynamicRange: dynamicRange)
    }
    nonisolated var isProgressiveFastStart: Bool { audioURL == nil && videoStream == nil }
    nonisolated func satisfiesPreferredQuality(_ preferredQuality: Int) -> Bool {
        guard isPlayable, quality == preferredQuality else { return false }
        guard [116, 74].contains(preferredQuality) else { return true }
        if let frameRate = DASHStream.numericFrameRate(from: frameRate) { return frameRate >= 50 }
        return title.contains("高帧") || title.contains("60") || badge?.contains("高帧") == true || badge?.contains("60") == true
    }
    nonisolated var videoAspectRatio: Double? {
        if let s = videoStream, let w = s.width, let h = s.height, w > 0, h > 0 { return Double(w) / Double(h) }
        guard let parts = resolution?.lowercased().replacingOccurrences(of: " ", with: "").split(separator: "x"),
            parts.count == 2, let w = Double(parts[0]), let h = Double(parts[1]), w > 0, h > 0
        else { return nil }
        return w / h
    }
    nonisolated var isPortraitVideo: Bool { (videoAspectRatio ?? 1) < 0.9 }
    nonisolated var qualityBadge: String? {
        if quality == 129 || title.localizedCaseInsensitiveContains("Vivid") { return "HDR Vivid" }
        if quality == 126 { return "杜比" }
        return isHDR ? "HDR" : badge?.emptyToNil
    }
    nonisolated var subtitle: String {
        var parts = [resolution, frameRateLabel, bitrateLabel, codec, isHDR ? "HDR" : nil].compactMap { $0 }
        if let badge, !badge.isEmpty, !parts.contains(badge) { parts.append(badge) }
        if !isPlayable, !isAvailabilityPending { parts.append(unavailableReason) }
        return parts.joined(separator: " · ")
    }
    nonisolated var qualityMenuTitle: String {
        let base = BiliVideoQuality.title(for: quality)
        return (!isPlayable && !isAvailabilityPending) ? "\(base)（\(unavailableReason)）" : base
    }
    nonisolated var compactAccessoryTitle: String {
        BiliVideoQuality.compactTitle(for: quality, fallback: title.replacingOccurrences(of: " ", with: ""))
    }
    nonisolated private var unavailableReason: String {
        if videoURL != nil, let reason = PlaybackCodecPolicy.unsupportedDynamicRangeReason(for: dynamicRange) {
            return reason
        }
        if let videoStream, !videoStream.isHardwareDecodingCompatibleVideo { return "当前设备暂不可播" }
        return "需要登录或权限"
    }
    nonisolated private var frameRateLabel: String? {
        if let display = DASHStream.displayFrameRate(from: frameRate) { return "\(display)fps" }
        if [116, 74].contains(quality) || title.contains("高帧") || title.contains("60")
            || badge?.contains("高帧") == true || badge?.contains("60") == true
        { return "60fps" }
        return nil
    }
    nonisolated private var bitrateLabel: String? {
        guard let bw = bandwidth, bw > 0 else { return nil }
        return bw >= 1_000_000
            ? "\(BiliFormatters.fixedDecimal(Double(bw) / 1_000_000, fractionDigits: 1)) Mbps"
            : "\(Int((Double(bw) / 1_000).rounded())) kbps"
    }
}

nonisolated struct PlaySupportFormat: Decodable, Sendable {
    let quality: Int?
    let format, newDescription, displayDescription, legacyDescription, superscript: String?
    let codecs: [String]?
    enum CodingKeys: String, CodingKey {
        case quality, format, superscript, codecs, newDescription = "new_description"
        case displayDescription = "display_desc", legacyDescription = "description"
    }
    nonisolated var title: String? { [newDescription, legacyDescription,
        displayDescription].compactMap { $0?.emptyToNil }.first }
    nonisolated var badge: String? { superscript?.emptyToNil }
    nonisolated var codecLabel: String? {
        guard let codecs, !codecs.isEmpty else { return nil }
        var labels = [String]()
        for codec in codecs {
            if let label = DASHStream.codecLabel(for: codec), !labels.contains(label) { labels.append(label) }
        }
        return labels.isEmpty ? nil : labels.joined(separator: "/")
    }
}

nonisolated struct PlayDURL: Decodable, Sendable {
    let url: String
    let backupURL: [String]?
    enum CodingKeys: String, CodingKey { case url, backupURL = "backup_url" }
    nonisolated var playURL: URL? { playURL(cdnPreference: .automatic) }
    nonisolated func playURL(cdnPreference: PlaybackCDNPreference) -> URL? {
        cdnPreference.preferredURLs(primary: URL(string: url),
            backups: backupURL?.compactMap(URL.init(string:)) ?? []).primary
    }
}

nonisolated struct DASHInfo: Sendable {
    let duration: Int?
    let video, audio: [DASHStream]?
    nonisolated var bestAudioStream: DASHStream? {
        audio?.filter(\.isHardwareDecodingCompatibleAudio).sorted {
            $0.audioPlaybackRank != $1.audioPlaybackRank
                ? $0.audioPlaybackRank < $1.audioPlaybackRank : ($0.bandwidth ?? 0) > ($1.bandwidth ?? 0)
        }.first
    }
    nonisolated func mergingStreams(from other: DASHInfo?) -> DASHInfo {
        DASHInfo(
            duration: duration ?? other?.duration, video: Self.mergedStreams(primary: video, secondary: other?.video),
            audio: Self.mergedStreams(primary: audio, secondary: other?.audio))
    }
    nonisolated fileprivate static func mergedStreams(primary: [DASHStream]?,
        secondary: [DASHStream]?) -> [DASHStream]? {
        var result = primary ?? []
        var seen = Set(result.map(streamKey))
        for stream in secondary ?? [] where seen.insert(streamKey(stream)).inserted { result.append(stream) }
        return result.isEmpty ? nil : result
    }
    nonisolated private static func streamKey(_ s: DASHStream) -> String {
        "\(s.id ?? 0)|\(s.codecs ?? "")|\(s.mimeType ?? "")|\(s.baseURL)"
    }
}

nonisolated extension DASHInfo: Decodable {
    enum CodingKeys: String, CodingKey { case duration, video, audio, dolby, flac }
    enum NestedMediaCodingKeys: String, CodingKey { case audio, video }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        duration = c.lossyInt(.duration)
        let dolby = try? c.nestedContainer(keyedBy: NestedMediaCodingKeys.self, forKey: .dolby)
        video = Self.mergedStreams(primary: try c.opt(.video), secondary: try dolby?.opt(.video))
        let flacAudio: DASHStream? = try (try? c.nestedContainer(keyedBy: NestedMediaCodingKeys.self,
            forKey: .flac))?.opt(.audio)
        let dolbyAudio: [DASHStream]? = try dolby?.opt(.audio)
        audio = Self.mergedStreams(primary: (flacAudio.map { [$0] } ?? []) + (dolbyAudio ?? []),
            secondary: try c.opt(.audio))
    }
}

nonisolated struct DASHStream: Decodable, Hashable, Sendable {
    let id: Int?
    let baseURL: String
    let backupURL: [String]?
    let bandwidth: Int?
    let codecs: String?
    let codecid, width, height: Int?
    let frameRate, mimeType: String?
    let segmentBase: DASHSegmentBase?
    enum CodingKeys: String, CodingKey {
        case id, bandwidth, codecs, codecid, width, height, mimeType, frameRate, mimeTypeAlt = "mime_type"
        case baseURL = "baseUrl", baseURLAlt = "base_url", backupURL = "backupUrl", backupURLAlt = "backup_url"
        case frameRateAlt = "frame_rate", segmentBase = "SegmentBase", segmentBaseAlt = "segment_base"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyInt(.id)
        baseURL = try c.firstOpt(.baseURL, .baseURLAlt) ?? ""
        backupURL = try c.firstOpt(.backupURL, .backupURLAlt)
        bandwidth = c.lossyInt(.bandwidth)
        codecs = try c.opt(.codecs)
        codecid = c.lossyInt(.codecid)
        width = c.lossyInt(.width)
        height = c.lossyInt(.height)
        frameRate = c.lossyStr(.frameRate, .frameRateAlt)
        mimeType = c.lossyStr(.mimeType, .mimeTypeAlt)
        segmentBase = try c.firstOpt(.segmentBase, .segmentBaseAlt)
    }
    nonisolated var playURL: URL? { playURL(cdnPreference: .automatic) }
    nonisolated func playURL(cdnPreference: PlaybackCDNPreference) -> URL? {
        cdnPreference.preferredURLs(primary: URL(string: baseURL), backups: backupPlayURLs).primary
    }
    nonisolated func playURL(cdnPreference: PlaybackCDNPreference, prefersBackup: Bool) -> URL? {
        playURL(cdnPreference: prefersBackup ? .backupURL : cdnPreference)
    }
    nonisolated var backupPlayURLs: [URL] { backupURL?.compactMap(URL.init(string:)) ?? [] }
    nonisolated func backupPlayURLs(cdnPreference: PlaybackCDNPreference) -> [URL] {
        cdnPreference.preferredURLs(primary: URL(string: baseURL), backups: backupPlayURLs).backups
    }
    nonisolated func backupPlayURLs(cdnPreference: PlaybackCDNPreference, prefersBackup: Bool) -> [URL] {
        backupPlayURLs(cdnPreference: prefersBackup ? .backupURL : cdnPreference)
    }
    nonisolated func playbackURLCandidates(cdnPreference: PlaybackCDNPreference) -> [URL] {
        let primary = URL(string: baseURL)
        let backups = backupPlayURLs
        let preferred = cdnPreference.preferredURLs(primary: primary, backups: backups)
        return (
            [preferred.primary].compactMap { $0 } + preferred.backups + [primary].compactMap { $0 } + backups
        )
            .removingDuplicates()
    }
    nonisolated func fallbackPlayURLs(cdnPreference: PlaybackCDNPreference, selectedURL: URL?) -> [URL] {
        playbackURLCandidates(cdnPreference: cdnPreference).filter { $0 != selectedURL }
    }
    nonisolated var codecLabel: String? { Self.codecLabel(for: codecs, codecid: codecid) }
    nonisolated var isHEVCVideoCodec: Bool {
        guard let lowered = codecs?.emptyToNil?.lowercased() else { return codecid == 12 }
        return lowered.contains("hvc1") || lowered.contains("hev1") || lowered.contains("dvh1") || lowered.contains("dvhe")
    }
    nonisolated var isDolbyVisionVideoCodec: Bool {
        guard let lowered = codecs?.emptyToNil?.lowercased() else { return false }
        return lowered.contains("dvh1") || lowered.contains("dvhe")
    }
    nonisolated var isAVCVideoCodec: Bool {
        guard let lowered = codecs?.emptyToNil?.lowercased() else { return codecid == 7 }
        return lowered.contains("avc1") || lowered.contains("avc3")
    }
    nonisolated var isAV1VideoCodec: Bool {
        guard let lowered = codecs?.emptyToNil?.lowercased() else { return codecid == 13 }
        return lowered.contains("av01")
    }
    nonisolated var isAACAudioCodec: Bool { codecs?.emptyToNil?.lowercased().contains("mp4a") ?? true }
    nonisolated var isDolbyCompatibleAudioCodec: Bool {
        guard let lowered = codecs?.emptyToNil?.lowercased() else { return false }
        return lowered.contains("ec-3") || lowered.contains("ac-3")
    }
    nonisolated var isLosslessAudioCodec: Bool {
        guard let lowered = codecs?.emptyToNil?.lowercased() else { return false }
        return lowered.contains("flac") || lowered.contains("alac")
    }
    nonisolated var audioPlaybackRank: Int {
        if isAACAudioCodec { return 0 }
        if isDolbyCompatibleAudioCodec { return 1 }
        return isLosslessAudioCodec ? 2 : 3
    }
    nonisolated static func codecLabel(for codecs: String?, codecid: Int? = nil) -> String? {
        if let codecs, !codecs.isEmpty {
            let mappings: [([String], String)] = [(["dvh1", "dvhe"], "Dolby Vision"), (["hev", "hvc"], "HEVC"),
                (["av01"], "AV1"), (["avc"], "AVC"), (["mp4a"], "AAC"), (["ec-3", "ac-3"], "Dolby Audio"),
                (["flac"], "FLAC"), (["alac"], "ALAC")]
            for (tokens, label) in mappings where tokens.contains(where: { codecs.localizedCaseInsensitiveContains(
                $0) }) {
                return label
            }
            return codecs
        }
        return [7: "AVC", 12: "HEVC", 13: "AV1"][codecid ?? 0]
    }
    nonisolated var resolutionLabel: String? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return "\(width)x\(height)"
    }
    nonisolated var hlsDimensions: CGSize? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }
    nonisolated var displayFrameRate: String? { Self.displayFrameRate(from: frameRate) }
    nonisolated var isHardwareDecodingCompatibleVideo: Bool {
        if isAV1VideoCodec { return PlaybackCodecPolicy.canDecodeAV1 }
        if isHEVCVideoCodec { return PlaybackCodecPolicy.canDecodeHEVC }
        if PlaybackCodecPolicy.requiresHEVCPlayback, !PlaybackCodecPolicy.allowsNonHEVCHardwareFallback { return false }
        guard let lowered = codecs?.emptyToNil?.lowercased() else { return codecid == 7 }
        return lowered.contains("avc1") || lowered.contains("avc3") || lowered.contains("dvh1") || lowered.contains("dvhe")
    }
    nonisolated var isHardwareDecodingCompatibleAudio: Bool {
        if PlaybackCodecPolicy.requiresAACAudioPlayback {
            return isAACAudioCodec || isDolbyCompatibleAudioCodec || isLosslessAudioCodec
        }
        guard let lowered = codecs?.emptyToNil?.lowercased() else { return true }
        return ["mp4a", "alac", "ac-3", "ec-3", "opus"].contains { lowered.contains($0) }
    }
    nonisolated static func displayFrameRate(from rawValue: String?) -> String? {
        guard let value = numericFrameRate(from: rawValue) else { return rawValue?.trimmedNil }
        let rounded = value.rounded()
        return abs(rounded - value) < 0.05
            ? String(Int(rounded)) : BiliFormatters.fixedDecimal(value, fractionDigits: 1)
    }
    nonisolated static func numericFrameRate(from rawValue: String?) -> Double? {
        guard let trimmed = rawValue?.trimmedNil else { return nil }
        if let value = Double(trimmed) { return value }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let num = Double(parts[0]), let den = Double(parts[1]), den != 0 else { return nil }
        return num / den
    }
}

nonisolated struct DASHSegmentBase: Decodable, Hashable, Sendable {
    let initialization, indexRange: String?
    enum CodingKeys: String, CodingKey {
        case initialization, indexRange, initializationAlt = "Initialization", indexRangeAlt = "index_range"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        initialization = c.lossyStr(.initialization, .initializationAlt)
        indexRange = c.lossyStr(.indexRange, .indexRangeAlt)
    }
    nonisolated var initializationByteRange: HTTPByteRange? { HTTPByteRange(rawValue: initialization) }
    nonisolated var indexByteRange: HTTPByteRange? { HTTPByteRange(rawValue: indexRange) }
}

nonisolated struct HTTPByteRange: Hashable, Sendable {
    let start, endInclusive: Int64
    nonisolated var length: Int64 { max(endInclusive - start + 1, 0) }
    nonisolated init(start: Int64, endInclusive: Int64) {
        self.start = start
        self.endInclusive = endInclusive
    }
    nonisolated init?(httpHeaderValue: String?) {
        guard let normalized = httpHeaderValue?.trimmedNil?.lowercased(), normalized.hasPrefix("bytes=") else {
            return nil
        }
        let payload = String(normalized.dropFirst("bytes=".count))
        if let range = HTTPByteRange(rawValue: payload) {
            self = range
            return
        }
        let parts = payload.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        if parts[0].isEmpty, let suffixLength = Int64(parts[1]), suffixLength > 0 {
            self.init(start: -suffixLength, endInclusive: -1)
        } else if parts[1].isEmpty, let start = Int64(parts[0]), start >= 0 {
            self.init(start: start, endInclusive: .max)
        } else { return nil }
    }
    nonisolated init?(rawValue: String?) {
        guard let rawValue else { return nil }
        let parts = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let start = Int64(parts[0]), let end = Int64(parts[1]), start >= 0, end >= start else {
            return nil
        }
        self.init(start: start, endInclusive: end)
    }
    nonisolated func clamped(toLength length: Int64) -> HTTPByteRange? {
        guard length > 0 else { return nil }
        if start < 0, endInclusive == -1 {
            let suffixLength = min(-start, length)
            return HTTPByteRange(start: length - suffixLength, endInclusive: length - 1)
        }
        let lower = min(max(start, 0), length - 1)
        return HTTPByteRange(start: lower, endInclusive: min(max(endInclusive, lower), length - 1))
    }
}
