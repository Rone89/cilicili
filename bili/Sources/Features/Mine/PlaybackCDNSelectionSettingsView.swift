import Combine
import SwiftUI

@MainActor
final class PlaybackCDNSelectionViewModel: ObservableObject {
    @Published var probeScope: PlaybackCDNProbeScope = .domestic
    @Published var isProbing = false
    @Published var completedCount = 0
    @Published var totalCount = 0
    @Published var liveResultsByPreference: [PlaybackCDNPreference: PlaybackCDNProbeResult] = [:]
    @Published var probeMessage: String?
    @Published var customHostDraft = ""

    private var probeTask: Task<Void, Never>?

    deinit {
        probeTask?.cancel()
    }

    func syncInitialState(from libraryStore: LibraryStore) {
        customHostDraft = libraryStore.playbackCustomCDNHost ?? ""
        if let snapshot = libraryStore.playbackCDNProbeSnapshotForCurrentContext {
            for result in snapshot.results {
                if liveResultsByPreference[result.preference] == nil {
                    liveResultsByPreference[result.preference] = result
                }
            }
        }
    }

    func startProbe(libraryStore: LibraryStore, api: BiliAPIClient) {
        guard !isProbing else { return }

        let resolved = libraryStore.resolvedPlaybackCDNProbeVideo
        let contextKey = libraryStore.currentPlaybackCDNProbeContextKey
        let addressFamilyPreference = libraryStore.playbackNetworkAddressFamilyPreference
        let scope = probeScope
        let candidates = scope.candidates

        isProbing = true
        completedCount = 0
        totalCount = candidates.count
        for candidate in candidates {
            liveResultsByPreference.removeValue(forKey: candidate)
        }
        probeMessage = resolved.isFallbackSample
            ? "正在使用公开样本视频测速 \(scope.title)（\(candidates.count) 条）…"
            : "正在使用最近观看视频测速 \(scope.title)（\(candidates.count) 条）…"

        probeTask?.cancel()
        probeTask = Task { [weak self, weak libraryStore, api] in
            defer {
                if let self, !Task.isCancelled {
                    self.isProbing = false
                    self.probeTask = nil
                }
            }
            do {
                let snapshot = try await PlaybackCDNSettingsProbe.run(
                    video: resolved.video,
                    addressFamilyPreference: addressFamilyPreference,
                    scope: scope,
                    depth: .fullThroughput,
                    onProgress: { [weak self] result in
                        await MainActor.run {
                            guard let self, !Task.isCancelled else { return }
                            self.liveResultsByPreference[result.preference] = result
                            self.completedCount = min(self.completedCount + 1, self.totalCount)
                        }
                    },
                    fetchPlayURL: { video in
                        try await api.fetchPlayURLUncached(bvid: video.bvid, cid: video.cid)
                    }
                )
                try Task.checkCancellation()
                guard let self, let libraryStore else { return }
                guard contextKey == libraryStore.currentPlaybackCDNProbeContextKey else {
                    self.probeMessage = "网络或协议设置已变更，请重新测速。"
                    return
                }

                for result in snapshot.results {
                    self.liveResultsByPreference[result.preference] = result
                }
                let mergedSnapshot = self.mergedSnapshot(
                    from: snapshot,
                    existing: libraryStore.playbackCDNProbeSnapshotForCurrentContext
                )
                libraryStore.setPlaybackCDNProbeSnapshot(mergedSnapshot)

                if let recommended = mergedSnapshot.recommendedPreference,
                   let recommendedResult = mergedSnapshot.result(for: recommended) {
                    let sourceText = resolved.isFallbackSample ? "公开样本" : "最近观看视频"
                    self.probeMessage = "已完成（\(sourceText)）：最快 \(recommended.title)（\(recommendedResult.formattedMetricsSummary)）"
                } else {
                    self.probeMessage = "测速完成，未发现可用线路，已保留当前设置。"
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.probeMessage = "测速未完成：\(error.localizedDescription)"
            }
        }
    }

    func stopProbe() {
        probeTask?.cancel()
        probeTask = nil
        if isProbing {
            isProbing = false
            probeMessage = "已停止测速（已完成 \(completedCount)/\(totalCount)）"
        }
    }

    func commitCustomHost(libraryStore: LibraryStore) {
        let trimmed = customHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            customHostDraft = ""
            libraryStore.setPlaybackCustomCDNHost(nil)
            return
        }
        guard let normalized = PlaybackCDNPreference.normalizedCustomHost(trimmed) else { return }
        customHostDraft = normalized
        libraryStore.setPlaybackCustomCDNHost(normalized)
        libraryStore.setPlaybackCDNPreference(.custom)
    }

    func result(for preference: PlaybackCDNPreference, libraryStore: LibraryStore) -> PlaybackCDNProbeResult? {
        liveResultsByPreference[preference]
            ?? libraryStore.playbackCDNProbeSnapshotForCurrentContext?.result(for: preference)
    }

    func fastestActionableResult(libraryStore: LibraryStore) -> PlaybackCDNProbeResult? {
        var combined = [PlaybackCDNPreference: PlaybackCDNProbeResult]()
        if let snapshot = libraryStore.playbackCDNProbeSnapshotForCurrentContext {
            for item in snapshot.results {
                combined[item.preference] = item
            }
        }
        for (key, value) in liveResultsByPreference {
            combined[key] = value
        }
        return PlaybackCDNProbeService.sortedResults(Array(combined.values))
            .first(where: \.isActionableForPlaybackRecommendation)
    }

    private func mergedSnapshot(
        from fresh: PlaybackCDNProbeSnapshot,
        existing: PlaybackCDNProbeSnapshot?
    ) -> PlaybackCDNProbeSnapshot {
        guard let existing else { return fresh }
        var byPreference = Dictionary(uniqueKeysWithValues: existing.results.map { ($0.preference, $0) })
        for result in fresh.results {
            byPreference[result.preference] = result
        }
        let sorted = PlaybackCDNProbeService.sortedResults(Array(byPreference.values))
        let recommended = sorted.first(where: \.isActionableForPlaybackRecommendation)?.preference
        return PlaybackCDNProbeSnapshot(
            probedAt: fresh.probedAt,
            recommendedPreference: recommended,
            results: sorted
        )
    }
}

struct PlaybackCDNSelectionSettingsView: View {
    @ObservedObject var libraryStore: LibraryStore
    let api: BiliAPIClient
    @StateObject private var viewModel = PlaybackCDNSelectionViewModel()

    var body: some View {
        List {
            probeControlSection
            groupSection(.smart)
            groupSection(.domestic)
            groupSection(.overseas)
            customSection
            audioCDNSection
        }
        .tint(libraryStore.appTintColor)
        .listStyle(.insetGrouped)
        .standardPageHorizontalContentMargins(libraryStore.standardPageHorizontalInset)
        .nativeTopScrollEdgeEffect()
        .hiddenInlineNavigationTitle()
        .task {
            viewModel.syncInitialState(from: libraryStore)
        }
        .onChange(of: libraryStore.playbackCustomCDNHost) { _, host in
            viewModel.customHostDraft = host ?? ""
        }
        .onDisappear {
            viewModel.stopProbe()
        }
    }

    private var probeControlSection: some View {
        Section {
            HStack(spacing: 8) {
                MineSettingsLabel("当前生效", systemImage: "network")
                Spacer(minLength: 8)
                Text(activeSelectionSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
            }

            if let avoidanceDescription = libraryStore.activePlaybackCDNAvoidanceDescription {
                Label("临时避让：\(avoidanceDescription)", systemImage: "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Picker("测速范围", selection: $viewModel.probeScope) {
                ForEach(PlaybackCDNProbeScope.allCases) { scope in
                    Text(scope.title).tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .disabled(viewModel.isProbing)

            Button {
                if viewModel.isProbing {
                    viewModel.stopProbe()
                } else {
                    viewModel.startProbe(libraryStore: libraryStore, api: api)
                }
            } label: {
                HStack(spacing: 8) {
                    MineSettingsLabel(
                        viewModel.isProbing
                            ? "停止测速（\(viewModel.completedCount)/\(viewModel.totalCount)）"
                            : "一键测速（\(viewModel.probeScope.title)）",
                        systemImage: viewModel.isProbing ? "stop.circle" : "speedometer"
                    )
                    Spacer()
                    if viewModel.isProbing {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }

            if let fastest = viewModel.fastestActionableResult(libraryStore: libraryStore),
               fastest.preference != libraryStore.playbackCDNPreference {
                Button {
                    libraryStore.setPlaybackCDNPreference(fastest.preference)
                } label: {
                    HStack(spacing: 8) {
                        MineSettingsLabel(
                            "切到最快：\(fastest.preference.title)",
                            systemImage: "bolt.fill"
                        )
                        Spacer(minLength: 8)
                        Text(fastest.formattedMetricsSummary)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.green)
                    }
                }
            }

            if let message = viewModel.probeMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("CDN 测速")
        } footer: {
            Text("测速通过拉取轻量真实视频分段（Wi-Fi 512 KB / 蜂窝 256 KB）同时评估延迟与真实吞吐，点击下方任意线路即可直接切换。")
        }
    }

    private func groupSection(_ group: PlaybackCDNGroup) -> some View {
        Section {
            ForEach(PlaybackCDNPreference.preferences(in: group)) { preference in
                cdnRow(for: preference)
            }
        } header: {
            Text(group.title)
        } footer: {
            Text(group.footer)
        }
    }

    private var customSection: some View {
        Section {
            if PlaybackCDNPreference.custom.isManualHost {
                cdnRow(for: .custom)
            }

            TextField(
                "upos-sz-mirrorali.bilivideo.com",
                text: $viewModel.customHostDraft
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
            .onSubmit {
                viewModel.commitCustomHost(libraryStore: libraryStore)
            }

            if let normalizedCustomHost {
                LabeledContent("规范 Host", value: normalizedCustomHost)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if !trimmedCustomHostDraft.isEmpty {
                MineSettingsLabel("Host 格式无效", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Button {
                viewModel.commitCustomHost(libraryStore: libraryStore)
            } label: {
                MineSettingsLabel(
                    trimmedCustomHostDraft.isEmpty ? "清除自定义 CDN" : "保存并启用自定义 CDN",
                    systemImage: "checkmark.circle"
                )
            }
            .disabled(isCustomHostDraftInvalid)
        } header: {
            Text(PlaybackCDNGroup.custom.title)
        } footer: {
            Text(PlaybackCDNGroup.custom.footer)
        }
    }

    private var audioCDNSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { libraryStore.prefersBackupAudioURL },
                set: { libraryStore.setPrefersBackupAudioURL($0) }
            )) {
                VStack(alignment: .leading, spacing: 3) {
                    MineSettingsLabel("音频不跟随手动 CDN", systemImage: "speaker.wave.2")
                    Text("音频改用接口下发的纯净备用镜像，可减少部分视频无声或 403。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("音频线路")
        }
    }

    private func cdnRow(for preference: PlaybackCDNPreference) -> some View {
        let isSelected = libraryStore.playbackCDNPreference == preference
        let result = viewModel.result(for: preference, libraryStore: libraryStore)
        let isPendingCurrentProbe = viewModel.isProbing
            && viewModel.probeScope.candidates.contains(preference)
            && viewModel.liveResultsByPreference[preference] == nil

        return Button {
            libraryStore.setPlaybackCDNPreference(preference)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(preference.title)
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if libraryStore.playbackCDNPreference == .automatic,
                           libraryStore.automaticPlaybackCDNRecommendation == preference {
                            Text("当前优选")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(libraryStore.appTintColor.opacity(0.14), in: Capsule())
                                .foregroundStyle(libraryStore.appTintColor)
                        }
                    }

                    if let subtitle = rowSubtitle(for: preference, result: result) {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 8)

                if isPendingCurrentProbe {
                    ProgressView()
                        .controlSize(.small)
                } else if preference == .automatic,
                          let recommended = libraryStore.automaticPlaybackCDNRecommendation,
                          let recommendedResult = viewModel.result(for: recommended, libraryStore: libraryStore) {
                    Text(recommendedResult.formattedMetricsSummary)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if let result, preference.isManualHost {
                    Text(result.formattedMetricsSummary)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(metricColor(for: result))
                        .lineLimit(1)
                }

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(libraryStore.appTintColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func rowSubtitle(
        for preference: PlaybackCDNPreference,
        result: PlaybackCDNProbeResult?
    ) -> String? {
        if let host = preference.host {
            if let result, !result.didSucceed, !result.isCandidateCompatible {
                return "\(host) · \(result.userFacingStatus)"
            }
            if let result, result.isThrottledThroughput {
                return "\(host) · 带宽偏低"
            }
            return host
        }
        return preference.detail
    }

    private func metricColor(for result: PlaybackCDNProbeResult) -> Color {
        if result.didSucceed {
            if result.isThrottledThroughput {
                return .orange
            }
            return result.isWeakReference ? .secondary : .green
        }
        return result.isCandidateCompatible ? .secondary : .orange
    }

    private var activeSelectionSummary: String {
        if libraryStore.playbackCDNPreference == .automatic {
            if let recommended = libraryStore.automaticPlaybackCDNRecommendation {
                if let result = viewModel.result(for: recommended, libraryStore: libraryStore) {
                    return "自动 · \(recommended.title)（\(result.formattedMetricsSummary)）"
                }
                return "自动 · \(recommended.title)"
            }
            return "自动选择（自动避开 PCDN）"
        }
        let preference = libraryStore.playbackCDNPreference
        if let result = viewModel.result(for: preference, libraryStore: libraryStore),
           result.didSucceed {
            return "\(preference.title)（\(result.formattedMetricsSummary)）"
        }
        return preference.title
    }

    private var trimmedCustomHostDraft: String {
        viewModel.customHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedCustomHost: String? {
        PlaybackCDNPreference.normalizedCustomHost(viewModel.customHostDraft)
    }

    private var isCustomHostDraftInvalid: Bool {
        !trimmedCustomHostDraft.isEmpty && normalizedCustomHost == nil
    }
}
