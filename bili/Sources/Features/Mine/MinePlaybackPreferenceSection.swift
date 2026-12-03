import SwiftUI

struct MinePlaybackPreferenceSection<ProbeSummary: View>: View {
    @Environment(\.restrictsHomeFeedLayoutToAdaptiveGrid) private var showsLargeScreenRotationSettings
    @ObservedObject var libraryStore: LibraryStore
    let api: BiliAPIClient
    let showsBasicPreferences: Bool
    let showsAdvancedPreferences: Bool
    let playbackPreferenceSummary: AnyView
    let playbackCDNProbeRefreshIntervalTitle: String
    let isProbingPlaybackCDN: Bool
    let playbackCDNProbeMessage: String?
    let probePlaybackCDN: () -> Void
    @Binding var showsAdvancedPlaybackSettings: Bool
    @Binding var playbackCustomCDNHostDraft: String
    let commitPlaybackCustomCDNHost: () -> Void
    @ViewBuilder let probeSummary: () -> ProbeSummary

    var body: some View {
        if showsBasicPreferences {
            Section("播放行为") {
                playbackPreferenceSummary
                videoDetailAutoplayToggle
                videoPlaybackOrderPicker
                if showsLargeScreenRotationSettings {
                    videoDetailLandscapeRotationAutoFullscreenToggle
                }
                pictureInPictureToggle
                playbackHistorySyncThresholdPicker
            }

            Section("画质与解码") {
                preferredVideoQualityPicker
                cellularPreferredVideoQualityPicker
                videoCodecPreferenceLink
                playbackCDNLink
                forceHardwareDecodeToggle
            }

            Section("手势与播放参数") {
                threeZoneVerticalGestureToggle
                pinchFullscreenGestureToggle
                highEnergyCurveToggle
                defaultPlaybackRatePicker
                subtitlePreferencePicker
            }
        }

        if showsAdvancedPreferences {
            Section {
                advancedPlaybackSettingsToggle
                if showsAdvancedPlaybackSettings {
                    playbackStreamSourcePicker
                    playbackCDNLink
                    prefersBackupAudioURLToggle
                    playbackCustomCDNHostEditor
                    playbackCDNProbeRefreshPolicyPicker
                    playbackCDNProbeRefreshPolicyDetail
                    playbackNetworkAddressFamilyPicker
                    playbackNetworkAddressFamilyNotice
                    playbackCDNProbeButton
                    playbackCDNProbeMessageText
                    probeSummary()
                } else {
                    advancedPlaybackSummary
                }
            } header: {
                MineSettingsSectionHeader(
                    "高级播放设置",
                    info: showsAdvancedPlaybackSettings
                        ? "高级选项会影响播放线路、取流来源和诊断信息；不确定时保持自动即可。"
                        : "遇到地区网络异常或需要诊断时再打开。"
                )
            }
        }
    }

    private var advancedPlaybackSettingsToggle: some View {
        Toggle(isOn: $showsAdvancedPlaybackSettings) {
            MineSettingsLabel("显示高级选项", systemImage: "slider.horizontal.3")
        }
        .animation(.easeInOut(duration: 0.2), value: showsAdvancedPlaybackSettings)
    }

    private var advancedPlaybackSummary: some View {
        HStack(spacing: 8) {
            MineSettingsLabel("当前线路", systemImage: "network")
            Spacer(minLength: 8)
            Text(advancedPlaybackSummaryText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
    }

    private var advancedPlaybackSummaryText: String {
        let cdnTitle = libraryStore.playbackCDNPreference == .automatic
            ? "智能选择"
            : libraryStore.playbackCDNPreference.title
        let networkTitle = libraryStore.playbackNetworkAddressFamilyPreference == .automatic
            ? "自动网络"
            : libraryStore.playbackNetworkAddressFamilyPreference.title
        return "\(cdnTitle) · \(networkTitle) · 蜂窝 B 站域名优先"
    }

    private var pictureInPictureToggle: some View {
        Toggle(isOn: Binding(
            get: { libraryStore.pictureInPictureEnabled },
            set: { libraryStore.setPictureInPictureEnabled($0) }
        )) {
            MineSettingsLabel("画中画播放", systemImage: "pip")
        }
    }

    private var videoDetailAutoplayToggle: some View {
        Toggle(isOn: Binding(
            get: { libraryStore.videoDetailAutoplayEnabled },
            set: { libraryStore.setVideoDetailAutoplayEnabled($0) }
        )) {
            MineSettingsLabel(
                "进入详情自动播放",
                systemImage: "play.circle",
                info: "关闭后，进入视频详情页会先停在首帧，需手动点播放。"
            )
        }
    }

    private var videoPlaybackOrderPicker: some View {
        Picker(selection: Binding(
            get: { libraryStore.videoPlaybackOrder },
            set: { libraryStore.setVideoPlaybackOrder($0) }
        )) {
            ForEach(VideoPlaybackOrder.allCases) { order in
                Text(order.title).tag(order)
            }
        } label: {
            MineSettingsLabel("播放顺序", systemImage: "repeat")
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("mine.settings.playback.videoPlaybackOrder")
    }

    private var videoDetailLandscapeRotationAutoFullscreenToggle: some View {
        Toggle(isOn: Binding(
            get: { libraryStore.videoDetailLandscapeRotationAutoFullscreenEnabled },
            set: { libraryStore.setVideoDetailLandscapeRotationAutoFullscreenEnabled($0) }
        )) {
            MineSettingsLabel(
                "竖屏转横屏自动全屏",
                systemImage: "rectangle.landscape.rotate",
                info: "开启后，在视频播放页由竖屏旋转至横屏会直接进入全屏，点退出全屏可切回横屏分栏布局。"
            )
        }
        .accessibilityIdentifier("settings.playback.landscapeRotationAutoFullscreen")
    }

    private var playbackHistorySyncThresholdPicker: some View {
        Picker(selection: Binding<Int>(
            get: { libraryStore.playbackHistorySyncThresholdSeconds },
            set: { libraryStore.setPlaybackHistorySyncThresholdSeconds($0) }
        )) {
            ForEach(LibraryStore.supportedPlaybackHistorySyncThresholdSeconds, id: \.self) { seconds in
                Text("\(seconds) 秒").tag(seconds)
            }
        } label: {
            MineSettingsLabel(
                "观看记录同步门槛",
                systemImage: "clock.arrow.circlepath",
                info: "播放满 \(libraryStore.playbackHistorySyncThresholdSeconds) 秒后同步观看记录并用于下次续播；未满不会上报。"
            )
        }
        .pickerStyle(.menu)
    }

    private var preferredVideoQualityPicker: some View {
        Picker(selection: Binding<Int>(
            get: { libraryStore.preferredVideoQuality ?? 0 },
            set: { libraryStore.setPreferredVideoQuality($0 == 0 ? nil : $0) }
        )) {
            Text(LibraryStore.videoQualityTitle(nil)).tag(0)
            ForEach(LibraryStore.supportedVideoQualities, id: \.self) { quality in
                Text(LibraryStore.videoQualityTitle(quality)).tag(quality)
            }
        } label: {
            MineSettingsLabel("默认画质", systemImage: "play.rectangle")
        }
        .pickerStyle(.menu)
    }

    private var cellularPreferredVideoQualityPicker: some View {
        Picker(selection: Binding<Int>(
            get: { libraryStore.cellularPreferredVideoQuality ?? 0 },
            set: { libraryStore.setCellularPreferredVideoQuality($0 == 0 ? nil : $0) }
        )) {
            Text(LibraryStore.videoQualityTitle(nil)).tag(0)
            ForEach(LibraryStore.supportedVideoQualities, id: \.self) { quality in
                Text(LibraryStore.videoQualityTitle(quality)).tag(quality)
            }
        } label: {
            MineSettingsLabel("蜂窝网络画质", systemImage: "antenna.radiowaves.left.and.right")
        }
        .pickerStyle(.menu)
    }

    private var videoCodecPreferenceLink: some View {
        NavigationLink {
            VideoCodecSelectionSettingsView(libraryStore: libraryStore)
        } label: {
            LabeledContent {
                Text(libraryStore.videoCodecPreference.title)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            } label: {
                MineSettingsLabel("视频编码", systemImage: "film.stack")
            }
        }
    }

    private var forceHardwareDecodeToggle: some View {
        Toggle(isOn: Binding(
            get: { libraryStore.forceHardwareDecodeEnabled },
            set: { libraryStore.setForceHardwareDecodeEnabled($0) }
        )) {
            MineSettingsLabel("硬解优先", systemImage: "cpu")
        }
    }

    private var threeZoneVerticalGestureToggle: some View {
        Toggle(isOn: Binding(
            get: { libraryStore.playerThreeZoneVerticalGestureEnabled },
            set: { libraryStore.setPlayerThreeZoneVerticalGestureEnabled($0) }
        )) {
            MineSettingsLabel("视频三分手势", systemImage: "rectangle.split.3x1")
        }
        .accessibilityIdentifier("mine.settings.playback.threeZoneVerticalGesture")
    }

    private var pinchFullscreenGestureToggle: some View {
        Toggle(isOn: Binding(
            get: { libraryStore.playerPinchFullscreenGestureEnabled },
            set: { libraryStore.setPlayerPinchFullscreenGestureEnabled($0) }
        )) {
            MineSettingsLabel(
                "双指缩放全屏",
                systemImage: "arrow.up.left.and.arrow.down.right",
                info: "开启后，在视频窗口任意位置双指放大可进入全屏，双指缩小可退出全屏。"
            )
        }
        .accessibilityIdentifier("mine.settings.playback.pinchFullscreenGesture")
    }

    private var highEnergyCurveToggle: some View {
        Toggle(isOn: Binding(
            get: { libraryStore.playerHighEnergyCurveEnabled },
            set: { libraryStore.setPlayerHighEnergyCurveEnabled($0) }
        )) {
            MineSettingsLabel(
                "高能进度条",
                systemImage: "waveform.path.ecg",
                info: "在视频播放进度条上方叠加高能弹幕热度曲线，便于快速定位精彩片段。"
            )
        }
        .accessibilityIdentifier("mine.settings.playback.highEnergyCurve")
    }

    private var playbackStreamSourcePicker: some View {
        Picker(selection: Binding(
            get: { libraryStore.playbackStreamSourcePreference },
            set: { libraryStore.setPlaybackStreamSourcePreference($0) }
        )) {
            ForEach(PlaybackStreamSourcePreference.allCases) { source in
                Text(source.title).tag(source)
            }
        } label: {
            MineSettingsLabel("播放取流来源", systemImage: "antenna.radiowaves.left.and.right")
        }
        .pickerStyle(.menu)
    }

    private var playbackCDNLink: some View {
        NavigationLink {
            PlaybackCDNSelectionSettingsView(libraryStore: libraryStore, api: api)
        } label: {
            LabeledContent {
                Text(playbackCDNLinkValue)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(1)
            } label: {
                MineSettingsLabel("CDN 线路", systemImage: "network")
            }
        }
        .accessibilityIdentifier("mine.settings.playback.cdnSelection")
    }

    private var playbackCDNLinkValue: String {
        if libraryStore.playbackCDNPreference == .automatic {
            if let recommended = libraryStore.automaticPlaybackCDNRecommendation {
                if let metrics = libraryStore.playbackCDNProbeSnapshotForCurrentContext?
                    .result(for: recommended)?.formattedMetricsSummary {
                    return "自动 · \(recommended.title) · \(metrics)"
                }
                return "自动 · \(recommended.title)"
            }
            return "自动选择"
        }
        return libraryStore.playbackCDNPreference.title
    }

    private var prefersBackupAudioURLToggle: some View {
        Toggle(isOn: Binding(
            get: { libraryStore.prefersBackupAudioURL },
            set: { libraryStore.setPrefersBackupAudioURL($0) }
        )) {
            MineSettingsLabel(
                "音频不跟随手动 CDN",
                systemImage: "speaker.wave.2",
                info: "优先采用纯净备用镜像，可减少部分视频无声。"
            )
        }
    }

    @ViewBuilder
    private var playbackCustomCDNHostEditor: some View {
        if libraryStore.playbackCDNPreference == .custom {
            TextField(
                "upos-sz-mirrorali.bilivideo.com",
                text: $playbackCustomCDNHostDraft
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
            .onSubmit(commitPlaybackCustomCDNHost)

            if let normalizedCustomCDNHost {
                LabeledContent("自定义 Host", value: normalizedCustomCDNHost)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if !playbackCustomCDNHostDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                MineSettingsLabel("Host 格式无效", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Button(action: commitPlaybackCustomCDNHost) {
                MineSettingsLabel("应用自定义 CDN", systemImage: "checkmark.circle")
            }
            .disabled(isCustomCDNHostDraftInvalid)
        }
    }

    private var normalizedCustomCDNHost: String? {
        PlaybackCDNPreference.normalizedCustomHost(playbackCustomCDNHostDraft)
    }

    private var isCustomCDNHostDraftInvalid: Bool {
        let trimmedHost = playbackCustomCDNHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmedHost.isEmpty && normalizedCustomCDNHost == nil
    }

    private var playbackCDNProbeRefreshPolicyPicker: some View {
        Picker(selection: Binding(
            get: { libraryStore.playbackCDNProbeRefreshPolicy },
            set: { libraryStore.setPlaybackCDNProbeRefreshPolicy($0) }
        )) {
            ForEach(PlaybackCDNProbeRefreshPolicy.allCases) { policy in
                Text(policy.title).tag(policy)
            }
        } label: {
            MineSettingsLabel(
                "CDN 自动测速",
                systemImage: "arrow.triangle.2.circlepath",
                info: libraryStore.playbackCDNProbeRefreshPolicy == .interval
                    ? nil
                    : "App 启动或回到前台时会刷新 CDN 参考；没有真实播放地址时只做 Host 弱参考，不更新自动推荐。"
            )
        }
        .pickerStyle(.menu)
    }

    @ViewBuilder
    private var playbackCDNProbeRefreshPolicyDetail: some View {
        if libraryStore.playbackCDNProbeRefreshPolicy == .interval {
            Stepper(
                value: Binding(
                    get: { libraryStore.playbackCDNProbeRefreshIntervalMinutes },
                    set: { libraryStore.setPlaybackCDNProbeRefreshIntervalMinutes($0) }
                ),
                in: LibraryStore.playbackCDNProbeRefreshIntervalRange,
                step: 15
            ) {
                MineSettingsLabel(
                    "测速间隔 \(playbackCDNProbeRefreshIntervalTitle)",
                    systemImage: "timer"
                )
            }
        }
    }

    private var playbackNetworkAddressFamilyPicker: some View {
        Picker(selection: Binding(
            get: { libraryStore.playbackNetworkAddressFamilyPreference },
            set: { libraryStore.setPlaybackNetworkAddressFamilyPreference($0) }
        )) {
            ForEach(PlaybackNetworkAddressFamilyPreference.allCases) { preference in
                Text(preference.title).tag(preference)
            }
        } label: {
            MineSettingsLabel("网络协议", systemImage: "point.3.connected.trianglepath.dotted")
        }
        .pickerStyle(.menu)
    }

    @ViewBuilder
    private var playbackNetworkAddressFamilyNotice: some View {
        if libraryStore.playbackNetworkAddressFamilyPreference != .automatic,
           libraryStore.playbackCDNProbeSnapshotForCurrentContext == nil {
            MineSettingsLabel("网络协议已切换，请重新测速 CDN 以生成匹配的新参考。", systemImage: "arrow.triangle.2.circlepath")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    private var playbackCDNProbeButton: some View {
        Button(action: probePlaybackCDN) {
            MineSettingsLabel(isProbingPlaybackCDN ? "测速中" : "测试 CDN 连通性", systemImage: "speedometer")
        }
        .disabled(isProbingPlaybackCDN)
        .accessibilityHint("获取最近观看视频的播放地址进行测试，不会开始播放")
    }

    @ViewBuilder
    private var playbackCDNProbeMessageText: some View {
        if let playbackCDNProbeMessage {
            Text(playbackCDNProbeMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var defaultPlaybackRatePicker: some View {
        Picker(selection: Binding(
            get: { libraryStore.defaultPlaybackRate },
            set: { libraryStore.setDefaultPlaybackRate($0) }
        )) {
            ForEach(BiliPlaybackRate.allCases) { rate in
                Text(rate.title).tag(rate.rawValue)
            }
        } label: {
            MineSettingsLabel("默认倍速", systemImage: "speedometer")
        }
        .pickerStyle(.menu)
    }

    /// 字幕选轨偏好（四档语义对齐 PiliPlus）。播放器内 CC 按钮仍可临时改轨。
    private var subtitlePreferencePicker: some View {
        Picker(selection: Binding(
            get: { libraryStore.videoSubtitlePreference },
            set: { libraryStore.setVideoSubtitlePreference($0) }
        )) {
            ForEach(VideoSubtitlePreference.allCases) { preference in
                Text(preference.title).tag(preference)
            }
        } label: {
            MineSettingsLabel("字幕", systemImage: "captions.bubble")
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("mine.settings.playback.subtitlePreference")
    }
}
