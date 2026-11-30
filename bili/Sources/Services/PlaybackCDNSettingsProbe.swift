import Foundation

nonisolated struct PlaybackCDNProbeVideo: Equatable, Sendable {
    let bvid: String
    let cid: Int
}

nonisolated enum PlaybackCDNSettingsProbe {
    /// Public sample video used as fallback when no local watch history is available yet,
    /// matching PiliPlus's CDN speed-test sample (`BV1fK4y1t7hj`).
    static let fallbackSampleVideo = PlaybackCDNProbeVideo(bvid: "BV1fK4y1t7hj", cid: 196_018_899)

    struct ResolvedProbeVideo: Equatable, Sendable {
        let video: PlaybackCDNProbeVideo
        let isFallbackSample: Bool
    }

    enum Failure: LocalizedError {
        case noPlayableURL

        var errorDescription: String? {
            "测速样本暂无可用播放地址，请稍后或播放其他视频后重试。"
        }
    }

    static func latestVideo(in progress: [StoredPlaybackProgress]) -> PlaybackCDNProbeVideo? {
        progress.sorted { $0.updatedAt > $1.updatedAt }.compactMap { item -> PlaybackCDNProbeVideo? in
            let bvid = item.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bvid.isEmpty, let cid = item.cid, cid > 0 else { return nil }
            return PlaybackCDNProbeVideo(bvid: bvid, cid: cid)
        }.first
    }

    static func resolveProbeVideo(in progress: [StoredPlaybackProgress]) -> ResolvedProbeVideo {
        if let recent = latestVideo(in: progress) {
            return ResolvedProbeVideo(video: recent, isFallbackSample: false)
        }
        return ResolvedProbeVideo(video: fallbackSampleVideo, isFallbackSample: true)
    }

    static func playbackURLs(in data: PlayURLData) -> [URL] {
        // Probe actual API URLs without applying a manual CDN rewrite or codec
        // selection. The probe request does not decode or start playback.
        var addresses = [String]()
        for stream in [data.dash?.video?.first, data.dash?.audio?.first].compactMap({ $0 }) {
            addresses += [stream.baseURL] + (stream.backupURL ?? [])
        }
        if let progressive = data.durl?.first {
            addresses += [progressive.url] + (progressive.backupURL ?? [])
        }
        var seen = Set<URL>()
        return addresses.compactMap(URL.init(string:)).filter {
            ["http", "https"].contains($0.scheme?.lowercased() ?? "")
                && $0.host != nil && seen.insert($0).inserted
        }
    }

    static func run(
        video: PlaybackCDNProbeVideo,
        addressFamilyPreference: PlaybackNetworkAddressFamilyPreference,
        scope: PlaybackCDNProbeScope = .all,
        depth: PlaybackCDNProbeDepth = .fullThroughput,
        onProgress: (@Sendable (PlaybackCDNProbeResult) async -> Void)? = nil,
        fetchPlayURL: @Sendable (PlaybackCDNProbeVideo) async throws -> PlayURLData,
        probe: (@Sendable (PlaybackNetworkAddressFamilyPreference, [URL]) async -> PlaybackCDNProbeSnapshot)? = nil
    ) async throws -> PlaybackCDNProbeSnapshot {
        try Task.checkCancellation()
        let data = try await fetchPlayURL(video)
        try Task.checkCancellation()
        let urls = playbackURLs(in: data)
        guard !urls.isEmpty else { throw Failure.noPlayableURL }
        let snapshot: PlaybackCDNProbeSnapshot
        if let probe {
            snapshot = await probe(addressFamilyPreference, urls)
        } else {
            snapshot = await PlaybackCDNProbeService.recommendedSnapshot(
                addressFamilyPreference: addressFamilyPreference,
                playbackURLs: urls,
                scope: scope,
                depth: depth,
                onProgress: onProgress
            )
        }
        try Task.checkCancellation()
        return snapshot
    }
}
