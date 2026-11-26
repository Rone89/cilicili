import Foundation

extension MinePlaybackSettingsView {
    func probePlaybackCDN() {
        startPlaybackCDNProbe(isAutomatic: false)
    }

    func refreshPlaybackCDNProbeIfNeeded() {
        guard playbackCDNProbeTask == nil else { return }
        guard libraryStore.needsPlaybackCDNProbeRefresh else { return }
        startPlaybackCDNProbe(isAutomatic: true)
    }

    func startPlaybackCDNProbe(isAutomatic: Bool) {
        guard !isProbingPlaybackCDN else { return }
        let resolved = libraryStore.resolvedPlaybackCDNProbeVideo
        let contextKey = libraryStore.currentPlaybackCDNProbeContextKey
        let addressFamilyPreference = libraryStore.playbackNetworkAddressFamilyPreference
        let depth: PlaybackCDNProbeDepth = isAutomatic ? .adaptiveThroughput : .fullThroughput
        isProbingPlaybackCDN = true
        playbackCDNProbeMessage = resolved.isFallbackSample
            ? "正在使用公开样本视频测试 CDN 吞吐与延迟…"
            : "正在使用最近观看视频的播放地址测试 CDN…"
        if !isAutomatic {
            playbackCDNSettingsSnapshot = nil
            playbackCDNSettingsContextKey = nil
        }

        playbackCDNProbeTask?.cancel()
        playbackCDNProbeTask = Task { @MainActor in
            defer {
                if !Task.isCancelled {
                    isProbingPlaybackCDN = false
                    playbackCDNProbeTask = nil
                }
            }
            do {
                let snapshot = try await PlaybackCDNSettingsProbe.run(
                    video: resolved.video,
                    addressFamilyPreference: addressFamilyPreference,
                    depth: depth,
                    fetchPlayURL: { [api] video in
                        try await api.fetchPlayURLUncached(bvid: video.bvid, cid: video.cid)
                    }
                )
                try Task.checkCancellation()
                guard contextKey == libraryStore.currentPlaybackCDNProbeContextKey else {
                    playbackCDNProbeMessage = "网络或协议设置已改变，请重新测试 CDN。"
                    return
                }
                playbackCDNSettingsSnapshot = snapshot
                playbackCDNSettingsContextKey = contextKey
                libraryStore.setPlaybackCDNProbeSnapshot(snapshot)
                if let preference = snapshot.recommendedPreference,
                   let result = snapshot.result(for: preference) {
                    let sourceText = resolved.isFallbackSample ? "公开样本视频" : "最近观看视频"
                    playbackCDNProbeMessage = "已使用\(sourceText)测速：推荐 \(preference.title)，\(result.formattedMetricsSummary)"
                } else {
                    playbackCDNProbeMessage = "未找到可用 CDN，已保留当前设置"
                }
                refreshPlaybackURLPreferenceSnapshots()
            } catch {
                guard !Task.isCancelled else { return }
                playbackCDNProbeMessage = "CDN 测试未完成：\(error.localizedDescription)"
            }
        }
    }

    func refreshPlaybackURLPreferenceSnapshots() {
        playbackURLPreferenceSnapshots = PlaybackURLPreferenceStore.shared.rankedSnapshots(limit: 8)
    }
}
