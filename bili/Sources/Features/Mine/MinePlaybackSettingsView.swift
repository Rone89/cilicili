import Combine
import Foundation
import SwiftUI

nonisolated enum PlaybackDiagnosticsPresentationPolicy {
    static let usesInlineAV1HardwareProbeDetail = true
}

nonisolated enum MinePlaybackQualityNetworkKind: String, Equatable, Sendable {
    case wifi
    case cellular

    var symbolName: String {
        switch self {
        case .wifi: "wifi"
        case .cellular: "cellularbars"
        }
    }

    var accessibilityNetworkTitle: String {
        switch self {
        case .wifi: "Wi-Fi"
        case .cellular: "蜂窝网络"
        }
    }

    func accessibilityLabel(for title: String) -> String {
        "\(title)（\(accessibilityNetworkTitle)）"
    }
}

struct MinePlaybackSettingsView: View {
    enum Mode: Equatable { case user, developer }
    @Environment(\.restrictsHomeFeedLayoutToAdaptiveGrid) private var showsLargeScreenRotationSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let libraryStore: LibraryStore
    let api: BiliAPIClient
    let mode: Mode
    @AppStorage("cc.bili.playback.showsAdvancedSettings.v1") private var showsAdvancedPlaybackSettings = false
    @State private var isProbingPlaybackCDN = false
    @State private var playbackCDNSettingsSnapshot: PlaybackCDNProbeSnapshot?
    @State private var playbackCDNSettingsContextKey: String?
    @State private var playbackCDNProbeMessage: String?
    @State private var playbackCDNProbeTask: Task<Void, Never>?
    @State private var isShowingPlaybackCDNProbeDetails = false
    @State private var playbackURLPreferenceSnapshots: [PlaybackURLPreferenceSnapshot] = []
    @State private var isShowingPlaybackURLPreferenceDetails = false
    @State private var playbackCustomCDNHostDraft = ""
    @State private var av1HardwareDecodeProbe = PlaybackCodecPolicy.av1HardwareDecodeProbe
    @State private var isShowingAV1HardwareDecodeResult = false
    init(libraryStore: LibraryStore, api: BiliAPIClient, mode: Mode = .user) {
        self.libraryStore = libraryStore
        self.api = api
        self.mode = mode
    }
    var body: some View {
        Form {
            if mode == .user {
                userPreferenceSections
                userToolsSection
            } else {
                developerAdvancedSection
                developerDiagnosticsSection
            }
        }.mineSettingsFormChrome(title: mode == .developer ? "播放高级选项" : "播放设置", tint: libraryStore.appTintColor).task {
            guard mode == .developer else { return }
            playbackCustomCDNHostDraft = libraryStore.playbackCustomCDNHost ?? ""
            refreshPlaybackURLPreferenceSnapshots()
            if playbackCDNProbeTask == nil, libraryStore.needsPlaybackCDNProbeRefresh {
                startPlaybackCDNProbe(isAutomatic: true)
            }
        }.onChange(of: libraryStore.playbackCustomCDNHost) { _, host in playbackCustomCDNHostDraft = host ?? "" }
            .onDisappear {
                playbackCDNProbeTask?.cancel()
                playbackCDNProbeTask = nil
                isProbingPlaybackCDN = false
            }
    }
    @ViewBuilder private var userPreferenceSections: some View {
        Section("播放行为") {
            VStack(alignment: .leading, spacing: 8) {
                MineSettingsLabel("当前配置").font(.subheadline.weight(.semibold))
                PlaybackSettingsWrappingFlowLayout(spacing: 8, rowSpacing: 8) {
                    MinePlaybackPreferenceChip(
                        title: LibraryStore.videoQualityTitle(libraryStore.preferredVideoQuality))
                    MinePlaybackPreferenceChip(title: libraryStore.videoCodecPreference.title)
                    if libraryStore.forceHardwareDecodeEnabled { MinePlaybackPreferenceChip(title: "硬解优先") }
                    MinePlaybackPreferenceChip(
                        title: BiliPlaybackRate(rawValue: libraryStore.defaultPlaybackRate)?.title
                            ?? "\(libraryStore.defaultPlaybackRate)x")
                }
            }.padding(.vertical, 4)
            MineSettingsToggle(
                "进入详情自动播放", info: "关闭后，进入视频详情页会先停在首帧，需手动点播放。", get: { libraryStore.videoDetailAutoplayEnabled },
                set: { libraryStore.setVideoDetailAutoplayEnabled($0) })
            MineSettingsMenuPicker(
                "播放顺序", get: { libraryStore.videoPlaybackOrder }, set: { libraryStore.setVideoPlaybackOrder($0) }
            ) { ForEach(VideoPlaybackOrder.allCases) { order in Text(order.title).tag(order) } }
            .accessibilityIdentifier("mine.settings.playback.videoPlaybackOrder")
            MineSettingsMenuPicker(
                "视频播放模式", info: HomeVideoPlaybackMode.settingsInfo,
                get: { libraryStore.homeVideoPlaybackMode }, set: { libraryStore.setHomeVideoPlaybackMode($0) }
            ) { ForEach(HomeVideoPlaybackMode.allCases) { mode in Text(mode.title).tag(mode) } }
            .accessibilityIdentifier("mine.settings.playback.videoPlaybackMode")
            if showsLargeScreenRotationSettings {
                MineSettingsToggle(
                    "竖屏转横屏自动全屏", info: "开启后，在视频播放页由竖屏旋转至横屏会直接进入全屏，点退出全屏可切回横屏分栏布局。",
                    get: { libraryStore.videoDetailLandscapeRotationAutoFullscreenEnabled },
                    set: { libraryStore.setVideoDetailLandscapeRotationAutoFullscreenEnabled($0) }
                ).accessibilityIdentifier("settings.playback.landscapeRotationAutoFullscreen")
            }
            MineSettingsToggle(
                "画中画播放", get: { libraryStore.pictureInPictureEnabled },
                set: { libraryStore.setPictureInPictureEnabled($0) })
            MineSettingsToggle(
                "返回应用自动继续播放",
                info: "未开启后台播放和系统画中画且播放中离开应用时，返回应用后自动继续播放。",
                get: { libraryStore.resumesPlaybackOnAppReturnEnabled },
                set: { libraryStore.setResumesPlaybackOnAppReturnEnabled($0) }
            ).accessibilityIdentifier("mine.settings.playback.resumesPlaybackOnAppReturn")
            MineSettingsMenuPicker(
                "观看记录同步门槛", info: "播放满 \(libraryStore.playbackHistorySyncThresholdSeconds) 秒后同步观看记录并用于下次续播；未满不会上报。",
                get: { libraryStore.playbackHistorySyncThresholdSeconds },
                set: { libraryStore.setPlaybackHistorySyncThresholdSeconds($0) }
            ) {
                ForEach(LibraryStore.supportedPlaybackHistorySyncThresholdSeconds, id: \.self) { seconds in
                    Text("\(seconds) 秒").tag(seconds)
                }
            }
        }
        Section("画质与解码") {
            videoQualityPicker(
                "视频默认画质", network: .wifi, get: { libraryStore.preferredVideoQuality },
                set: { libraryStore.setPreferredVideoQuality($0) }
            )
            .accessibilityIdentifier("mine.settings.playback.videoWifiQuality")
            videoQualityPicker(
                "视频默认画质", network: .cellular, get: { libraryStore.cellularPreferredVideoQuality },
                set: { libraryStore.setCellularPreferredVideoQuality($0) }
            )
            .accessibilityIdentifier("mine.settings.playback.videoCellularQuality")
            MineSettingsToggle(
                "免登录 1080P",
                info: "未登录状态下自动附加试看参数以获取 1080P 画质；关闭后按 B 站默认游客清晰度加载。",
                get: { libraryStore.anonymous1080PEnabled },
                set: { libraryStore.setAnonymous1080PEnabled($0) }
            )
            .accessibilityIdentifier("mine.settings.playback.anonymous1080P")
            liveQualityPicker(
                "直播默认画质", network: .wifi, get: { libraryStore.preferredLiveQuality },
                set: { libraryStore.setPreferredLiveQuality($0) }
            )
            .accessibilityIdentifier("mine.settings.playback.liveWifiQuality")
            liveQualityPicker(
                "直播默认画质", network: .cellular, get: { libraryStore.cellularPreferredLiveQuality },
                set: { libraryStore.setCellularPreferredLiveQuality($0) }
            )
            .accessibilityIdentifier("mine.settings.playback.liveCellularQuality")
            NavigationLink {
                VideoCodecSelectionSettingsView(libraryStore: libraryStore).bottomBarBackButton()
            } label: {
                LabeledContent {
                    Text(libraryStore.videoCodecPreference.title).foregroundStyle(.secondary).multilineTextAlignment(
                        .trailing)
                } label: {
                    MineSettingsLabel("视频编码")
                }
            }
            playbackCDNLink
            MineSettingsToggle(
                "硬解优先", get: { libraryStore.forceHardwareDecodeEnabled },
                set: { libraryStore.setForceHardwareDecodeEnabled($0) })
        }
        Section("手势与播放参数") {
            MineSettingsToggle(
                "竖屏原生右滑返回",
                info: "开启后，在视频流与竖屏播放模式下支持从画面任意位置右滑返回，并屏蔽画面左右滑调节进度（仍可拖动底部进度条；经典视频页与横屏全屏不受影响）。",
                get: { libraryStore.portraitNativeSwipeBackEnabled },
                set: { libraryStore.setPortraitNativeSwipeBackEnabled($0) }
            ).accessibilityIdentifier("mine.settings.playback.portraitNativeSwipeBack")
            MineSettingsToggle(
                "视频三分手势", get: { libraryStore.playerThreeZoneVerticalGestureEnabled },
                set: { libraryStore.setPlayerThreeZoneVerticalGestureEnabled($0) }
            ).accessibilityIdentifier("mine.settings.playback.threeZoneVerticalGesture")
            MineSettingsToggle(
                "双指缩放全屏", info: "开启后，在视频窗口任意位置双指放大可进入全屏，双指缩小可退出全屏。",
                get: { libraryStore.playerPinchFullscreenGestureEnabled },
                set: { libraryStore.setPlayerPinchFullscreenGestureEnabled($0) }
            ).accessibilityIdentifier("mine.settings.playback.pinchFullscreenGesture")
            MineSettingsToggle(
                "锁定倍速时隐藏倍速提醒",
                info: "开启后，长按上滑锁定倍速时不再常驻显示顶部倍速提醒；再次长按松手或手动切换倍速可恢复原倍速。",
                get: { libraryStore.hidesLockedSpeedBoostIndicator },
                set: { libraryStore.setHidesLockedSpeedBoostIndicator($0) }
            ).accessibilityIdentifier("mine.settings.playback.hidesLockedSpeedBoostIndicator")
            MineSettingsMenuPicker(
                "默认倍速", get: { libraryStore.defaultPlaybackRate }, set: { libraryStore.setDefaultPlaybackRate($0) }
            ) { ForEach(BiliPlaybackRate.allCases) { rate in Text(rate.title).tag(rate.rawValue) } }
            MineSettingsMenuPicker(
                "字幕", get: { libraryStore.videoSubtitlePreference },
                set: { libraryStore.setVideoSubtitlePreference($0) }
            ) { ForEach(VideoSubtitlePreference.allCases) { preference in Text(preference.title).tag(preference) } }
            .accessibilityIdentifier("mine.settings.playback.subtitlePreference")
        }
    }
    private func videoQualityPicker(
        _ title: String, network: MinePlaybackQualityNetworkKind, get: @escaping () -> Int?,
        set: @escaping (Int?) -> Void
    ) -> some View {
        Picker(selection: Binding(get: { get() ?? 0 }, set: { set($0 == 0 ? nil : $0) })) {
            Text(LibraryStore.videoQualityTitle(nil)).tag(0)
            ForEach(LibraryStore.supportedVideoQualities, id: \.self) { quality in
                Text(LibraryStore.videoQualityTitle(quality)).tag(quality)
            }
        } label: {
            qualityPickerLabel(title, network: network)
        }
        .pickerStyle(.menu)
    }
    private func liveQualityPicker(
        _ title: String, network: MinePlaybackQualityNetworkKind, get: @escaping () -> Int?,
        set: @escaping (Int?) -> Void
    ) -> some View {
        Picker(selection: Binding(get: { get() ?? 0 }, set: { set($0 == 0 ? nil : $0) })) {
            Text(LibraryStore.liveQualityTitle(nil)).tag(0)
            ForEach(LibraryStore.supportedLiveQualities, id: \.self) { quality in
                Text(LibraryStore.liveQualityTitle(quality)).tag(quality)
            }
        } label: {
            qualityPickerLabel(title, network: network)
        }
        .pickerStyle(.menu)
    }
    private func qualityPickerLabel(_ title: String, network: MinePlaybackQualityNetworkKind) -> some View {
        HStack(spacing: 6) {
            Text(title)
            Image(systemName: network.symbolName)
                .font(.footnote.weight(.medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.secondary)
                .frame(minWidth: 16, alignment: .center)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(network.accessibilityLabel(for: title))
    }
    private var playbackCDNLink: some View {
        NavigationLink {
            PlaybackCDNSelectionSettingsView(libraryStore: libraryStore, api: api).bottomBarBackButton()
        } label: {
            LabeledContent {
                Text(playbackCDNLinkValue).foregroundStyle(.secondary).multilineTextAlignment(.trailing).lineLimit(1)
            } label: {
                MineSettingsLabel("CDN 线路")
            }
        }.accessibilityIdentifier("mine.settings.playback.cdnSelection")
    }
    private var playbackCDNLinkValue: String {
        guard libraryStore.playbackCDNPreference == .automatic else { return libraryStore.playbackCDNPreference.title }
        guard let recommended = libraryStore.automaticPlaybackCDNRecommendation else { return "自动选择" }
        if let metrics = libraryStore.playbackCDNProbeSnapshotForCurrentContext?.result(for: recommended)?
            .formattedMetricsSummary
        {
            return "自动 · \(recommended.title) · \(metrics)"
        }
        return "自动 · \(recommended.title)"
    }
    private var userToolsSection: some View {
        Section("播放工具") {
            NavigationLink {
                SponsorBlockSettingsView(libraryStore: libraryStore).bottomBarBackButton()
            } label: {
                PlainSettingsNavigationRow(
                    title: "空降助手",
                    subtitle: libraryStore.sponsorBlockEnabled ? libraryStore.sponsorBlockDataSourceMode.title : "已关闭")
            }.accessibilityIdentifier("mine.playback.sponsorBlock")
            MineSettingsToggle(
                "视频窗口底部进度条", get: { libraryStore.showsVideoDetailPinnedProgressBar },
                set: { libraryStore.setShowsVideoDetailPinnedProgressBar($0) })
            MineSettingsMenuPicker(
                "听视频列表排序", get: { libraryStore.videoListenPlaylistSortOrder },
                set: { libraryStore.setVideoListenPlaylistSortOrder($0) }
            ) { ForEach(VideoListenPlaylistSortOrder.allCases) { order in MineSettingsLabel(order.title).tag(order) } }
        }
    }
    private var developerAdvancedSection: some View {
        Section {
            MineSettingsToggle("显示高级选项", isOn: $showsAdvancedPlaybackSettings).animation(
                reduceMotion ? nil : .easeInOut(duration: 0.2), value: showsAdvancedPlaybackSettings)
            if showsAdvancedPlaybackSettings {
                MineSettingsMenuPicker(
                    "播放取流来源", get: { libraryStore.playbackStreamSourcePreference },
                    set: { libraryStore.setPlaybackStreamSourcePreference($0) }
                ) { ForEach(PlaybackStreamSourcePreference.allCases) { source in Text(source.title).tag(source) } }
                playbackCDNLink
                MineSettingsToggle(
                    "音频不跟随手动 CDN", info: "优先采用纯净备用镜像，可减少部分视频无声。", get: { libraryStore.prefersBackupAudioURL },
                    set: { libraryStore.setPrefersBackupAudioURL($0) })
                if libraryStore.playbackCDNPreference == .custom {
                    PlaybackCustomCDNHostFields(
                        draft: $playbackCustomCDNHostDraft, libraryStore: libraryStore, hostLabel: "自定义 Host",
                        saveTitle: "应用自定义 CDN", clearTitle: "应用自定义 CDN")
                }
                MineSettingsMenuPicker(
                    "CDN 自动测速",
                    info: libraryStore.playbackCDNProbeRefreshPolicy == .interval
                        ? nil : "App 启动或回到前台时会刷新 CDN 参考；没有真实播放地址时只做 Host 弱参考，不更新自动推荐。",
                    get: { libraryStore.playbackCDNProbeRefreshPolicy },
                    set: { libraryStore.setPlaybackCDNProbeRefreshPolicy($0) }
                ) { ForEach(PlaybackCDNProbeRefreshPolicy.allCases) { policy in Text(policy.title).tag(policy) } }
                if libraryStore.playbackCDNProbeRefreshPolicy == .interval {
                    Stepper(
                        value: Binding(
                            get: { libraryStore.playbackCDNProbeRefreshIntervalMinutes },
                            set: { libraryStore.setPlaybackCDNProbeRefreshIntervalMinutes($0) }),
                        in: LibraryStore.playbackCDNProbeRefreshIntervalRange, step: 15
                    ) { MineSettingsLabel("测速间隔 \(playbackCDNProbeRefreshIntervalTitle)") }
                }
                MineSettingsMenuPicker(
                    "网络协议", get: { libraryStore.playbackNetworkAddressFamilyPreference },
                    set: { libraryStore.setPlaybackNetworkAddressFamilyPreference($0) }
                ) { ForEach(PlaybackNetworkAddressFamilyPreference.allCases) { pref in Text(pref.title).tag(pref) } }
                if libraryStore.playbackNetworkAddressFamilyPreference != .automatic,
                    libraryStore.playbackCDNProbeSnapshotForCurrentContext == nil
                {
                    MineSettingsLabel("网络协议已切换，请重新测速 CDN 以生成匹配的新参考。").font(.caption).foregroundStyle(.orange)
                }
                Button {
                    startPlaybackCDNProbe(isAutomatic: false)
                } label: {
                    MineSettingsLabel(isProbingPlaybackCDN ? "测速中" : "测试 CDN 连通性")
                }.disabled(isProbingPlaybackCDN).accessibilityHint("获取最近观看视频的播放地址进行测试，不会开始播放")
                if let playbackCDNProbeMessage {
                    Text(playbackCDNProbeMessage).font(.caption).foregroundStyle(.secondary)
                }
                playbackCDNProbeSummary
                playbackURLPreferenceSummary
            } else {
                let cdnTitle =
                    libraryStore.playbackCDNPreference == .automatic ? "智能选择" : libraryStore.playbackCDNPreference.title
                let networkTitle =
                    libraryStore.playbackNetworkAddressFamilyPreference == .automatic
                    ? "自动网络" : libraryStore.playbackNetworkAddressFamilyPreference.title
                HStack(spacing: 8) {
                    MineSettingsLabel("当前线路")
                    Spacer(minLength: 8)
                    Text("\(cdnTitle) · \(networkTitle) · 蜂窝 B 站域名优先").font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing).lineLimit(2)
                }
            }
        } header: {
            MineSettingsSectionHeader(
                "高级播放设置",
                info: showsAdvancedPlaybackSettings ? "高级选项会影响播放线路、播放来源和诊断信息；不确定时保持自动即可。" : "遇到地区网络异常或需要诊断时再打开。")
        }
    }
    private var developerDiagnosticsSection: some View {
        Section("播放与网络诊断") {
            MineSettingsToggle(
                "播放性能诊断", get: { libraryStore.playerPerformanceOverlayEnabled },
                set: { libraryStore.setPlayerPerformanceOverlayEnabled($0) })
            Button {
                Haptics.light()
                av1HardwareDecodeProbe = PlaybackCodecPolicy.av1HardwareDecodeProbe
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    isShowingAV1HardwareDecodeResult.toggle()
                }
                if isShowingAV1HardwareDecodeResult {
                    AccessibilityNotification.Announcement(
                        "AV1 硬解检测：\(av1HardwareDecodeProbe.settingsStatusTitle)。\(av1HardwareDecodeProbe.detail)"
                    ).post()
                }
            } label: {
                HStack(spacing: 8) {
                    MineSettingsLabel("检测 AV1 硬解")
                    Spacer(minLength: 8)
                    Text(av1HardwareDecodeProbe.settingsStatusTitle).foregroundStyle(.secondary)
                    Image(systemName: isShowingAV1HardwareDecodeResult ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            if PlaybackDiagnosticsPresentationPolicy.usesInlineAV1HardwareProbeDetail && isShowingAV1HardwareDecodeResult {
                HStack(alignment: .top, spacing: 8) {
                    Image(
                        systemName: av1HardwareDecodeProbe.isSupported
                            ? "checkmark.circle.fill" : "info.circle.fill"
                    )
                    .foregroundStyle(av1HardwareDecodeProbe.isSupported ? Color.green : Color.orange)
                    .accessibilityHidden(true)
                    Text(av1HardwareDecodeProbe.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("mine.settings.playback.av1InlineDetail")
            }
            NavigationLink {
                PlayerPerformanceLogView().bottomBarBackButton()
            } label: {
                PlainSettingsNavigationRow(title: "启动链路性能日志", subtitle: "首帧、准备和缓冲")
            }
            NavigationLink {
                PlaybackRecoveryTestSavedReportView().bottomBarBackButton()
            } label: {
                PlainSettingsNavigationRow(title: "自动恢复测试报告", subtitle: "查看并复制最近一轮自动测试结果")
            }
            NavigationLink {
                DanmakuStabilityDiagnosticsPage().navigationTitle("弹幕稳定性巡检报告")
                    .navigationBarTitleDisplayMode(.inline).bottomBarBackButton()
            } label: {
                PlainSettingsNavigationRow(title: "弹幕稳定性巡检报告", subtitle: "查看并复制最近一轮弹幕帧率、预热命中率与压测结果")
            }
            ForEach(Array(PlaybackPerformanceTestVideo.fixedSamples.enumerated()), id: \.element.id) { index, video in
                NavigationLink {
                    PlaybackPerformanceTestVideoView(testVideo: video).bottomBarBackButton()
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        MineSettingsLabel("测试视频 \(index + 1)")
                        Text(video.title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
            MineSettingsToggle(
                "旋转帧报告", get: { libraryStore.videoRotationFrameReportOverlayEnabled },
                set: { libraryStore.setVideoRotationFrameReportOverlayEnabled($0) })
            MineSettingsToggle(
                "视频详情导航时延诊断", get: { libraryStore.videoDetailNavigationLatencyDiagnosticsEnabled },
                set: { isEnabled in
                    if isEnabled { PlaybackDetailPerformanceMonitor.shared.clear() }
                    libraryStore.setVideoDetailNavigationLatencyDiagnosticsEnabled(isEnabled)
                })
            MineSettingsToggle(
                "播放控件边缘遮罩", get: { libraryStore.playerControlEdgeScrimEnabled },
                set: { libraryStore.setPlayerControlEdgeScrimEnabled($0) })
            MineSettingsToggle(
                "视频详情网络诊断", get: { libraryStore.showsVideoDetailNetworkDiagnosticsButton },
                set: { libraryStore.setShowsVideoDetailNetworkDiagnosticsButton($0) })
        }
    }
    private var activePlaybackCDNProbeSnapshot: PlaybackCDNProbeSnapshot? {
        if let playbackCDNSettingsSnapshot,
            playbackCDNSettingsContextKey == libraryStore.playbackCDNProbeRunKey
        {
            return playbackCDNSettingsSnapshot
        }
        return libraryStore.playbackCDNProbeSnapshotForCurrentContext
    }
    private var playbackCDNProbeRefreshIntervalTitle: String {
        let minutes = libraryStore.playbackCDNProbeRefreshIntervalMinutes
        return minutes >= 60 && minutes.isMultiple(of: 60) ? "\(minutes / 60) 小时" : "\(minutes) 分钟"
    }
    @ViewBuilder private var playbackCDNProbeSummary: some View {
        if let snapshot = activePlaybackCDNProbeSnapshot {
            let expired = snapshot.isExpired(freshnessInterval: libraryStore.playbackCDNProbeRefreshInterval)
            VStack(alignment: .leading, spacing: 8) {
                if let recommendation = snapshot.recommendedPreference,
                    let result = snapshot.result(for: recommendation)
                {
                    HStack {
                        Label(recommendation.title, systemImage: "checkmark.seal")
                        Spacer()
                        Text(result.formattedMetricsSummary).monospacedDigit()
                    }.font(.caption).foregroundStyle(.secondary)
                }
                Text("上次测速 \(snapshot.probedAt.formatted(date: .abbreviated, time: .shortened))").font(.caption2)
                    .foregroundStyle(expired ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                if snapshot.isWeakReferenceOnly {
                    Label("本次没有真实播放地址，只是 Host 连通性弱参考；403/959 不代表真实播放失败。", systemImage: "exclamationmark.triangle").font(
                        .caption2
                    ).foregroundStyle(.orange)
                }
                if libraryStore.playbackCDNPreference == .automatic,
                    let activeRecommendation = libraryStore.automaticPlaybackCDNRecommendation
                {
                    Label("测速参考 \(activeRecommendation.title)", systemImage: "bolt.horizontal").font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let avoidanceDescription = libraryStore.activePlaybackCDNAvoidanceDescription {
                    Label(
                        "临时避让 \(avoidanceDescription)",
                        systemImage: "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90"
                    ).font(.caption2).foregroundStyle(.orange)
                }
                if libraryStore.playbackNetworkAddressFamilyPreference != .automatic {
                    Label(
                        "协议偏好 \(libraryStore.playbackNetworkAddressFamilyPreference.title)",
                        systemImage: "point.3.connected.trianglepath.dotted"
                    ).font(.caption2).foregroundStyle(.secondary)
                }
                if expired {
                    Label(
                        "CDN 测速结果已超过 \(playbackCDNProbeRefreshIntervalTitle)，建议重新测速",
                        systemImage: "clock.badge.exclamationmark"
                    ).font(.caption2).foregroundStyle(.orange)
                }
                DisclosureGroup(isExpanded: $isShowingPlaybackCDNProbeDetails) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(snapshot.results) { result in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(result.preference.title).lineLimit(1)
                                    Spacer()
                                    Text(result.formattedMetricsSummary).monospacedDigit()
                                }.font(.caption)
                                HStack(spacing: 6) {
                                    Text(result.userFacingStatus)
                                    if let httpStatusTitle = result.httpStatusTitle { Text(httpStatusTitle) }
                                    if result.hostWasRewritten { Text("已重写 Host") }
                                    if result.isWeakReference { Text("弱参考") }
                                }.font(.caption2).lineLimit(2)
                                if let probedHost = result.probedHost {
                                    Text(
                                        [probedHost, result.probePathDescription].compactMap { $0 }.joined(
                                            separator: " · ")
                                    ).font(.caption2).lineLimit(2).foregroundStyle(.secondary)
                                }
                            }.foregroundStyle(.secondary)
                        }
                    }.padding(.top, 4)
                } label: {
                    Label("CDN 测速排行", systemImage: "list.number").font(.caption)
                }
            }.padding(.vertical, 2)
        }
    }
    @ViewBuilder private var playbackURLPreferenceSummary: some View {
        if let bestSnapshot = playbackURLPreferenceSnapshots.first {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    MineSettingsLabel("真实播放优先").font(.caption.weight(.semibold))
                    Spacer(minLength: 8)
                    Text(bestSnapshot.host).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                }
                Text("根据 AVPlayer 实际码率、传输耗时和新增 stall，在接口候选地址内自动修正 CDN Host 排序。").font(.caption2).foregroundStyle(
                    .secondary)
                DisclosureGroup(isExpanded: $isShowingPlaybackURLPreferenceDetails) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(playbackURLPreferenceSnapshots) { snapshot in
                            let kbps = snapshot.averageKilobytesPerSecond
                            let speed =
                                kbps <= 0
                                ? "吞吐 -"
                                : (kbps >= 1024 ? String(format: "%.1f MB/s", Double(kbps) / 1024) : "\(kbps) KB/s")
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Text(snapshot.host).font(.caption.monospaced()).lineLimit(1)
                                    Spacer(minLength: 8)
                                    Text("\(snapshot.averageMilliseconds) ms").font(.caption.monospacedDigit())
                                }
                                HStack(spacing: 8) {
                                    Text(snapshot.networkTitle)
                                    Text(speed)
                                    Text("失败 \(snapshot.failureRatePercent)%")
                                    Text("\(snapshot.attemptCount) 样本")
                                }.font(.caption2).foregroundStyle(snapshot.failureCount > 0 ? .orange : .secondary)
                                    .lineLimit(1)
                                Text("最近 \(snapshot.lastUpdatedAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }.padding(.vertical, 3)
                        }
                    }.padding(.top, 4)
                } label: {
                    MineSettingsLabel("真实播放排行").font(.caption)
                }
            }.padding(.vertical, 2)
        }
    }
    private func startPlaybackCDNProbe(isAutomatic: Bool) {
        guard !isProbingPlaybackCDN else { return }
        let resolved = libraryStore.resolvedPlaybackCDNProbeVideo
        let contextKey = libraryStore.playbackCDNProbeRunKey
        let addressFamilyPreference = libraryStore.playbackNetworkAddressFamilyPreference
        let depth: PlaybackCDNProbeDepth = isAutomatic ? .adaptiveThroughput : .fullThroughput
        isProbingPlaybackCDN = true
        playbackCDNProbeMessage = resolved.isFallbackSample ? "正在使用公开样本视频测试 CDN 吞吐与延迟…" : "正在使用最近观看视频的播放地址测试 CDN…"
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
                    video: resolved.video, addressFamilyPreference: addressFamilyPreference, depth: depth,
                    fetchPlayURL: { [api] video in try await api.fetchPlayURLUncached(bvid: video.bvid, cid: video.cid)
                    })
                try Task.checkCancellation()
                guard contextKey == libraryStore.playbackCDNProbeRunKey else {
                    playbackCDNProbeMessage = "网络、协议或自定义 CDN 已改变，请重新测试 CDN。"
                    return
                }
                playbackCDNSettingsSnapshot = snapshot
                playbackCDNSettingsContextKey = contextKey
                libraryStore.setPlaybackCDNProbeSnapshot(snapshot)
                if let preference = snapshot.recommendedPreference, let result = snapshot.result(for: preference) {
                    let sourceText = resolved.isFallbackSample ? "公开样本视频" : "最近观看视频"
                    playbackCDNProbeMessage =
                        "已使用\(sourceText)测速：推荐 \(preference.title)，\(result.formattedMetricsSummary)"
                } else {
                    playbackCDNProbeMessage = "未找到可用 CDN，已保留当前设置"
                }
                refreshPlaybackURLPreferenceSnapshots()
            } catch { if !Task.isCancelled { playbackCDNProbeMessage = "CDN 测试未完成：\(error.localizedDescription)" } }
        }
    }
    private func refreshPlaybackURLPreferenceSnapshots() {
        playbackURLPreferenceSnapshots = PlaybackURLPreferenceStore.shared.rankedSnapshots(limit: 8)
    }
}

private struct PlaybackCustomCDNHostFields: View {
    @Binding var draft: String
    let libraryStore: LibraryStore
    let hostLabel, saveTitle, clearTitle: String

    var body: some View {
        let isEmpty = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let normalized = PlaybackCDNPreference.normalizedCustomHost(draft)
        TextField("upos-sz-mirrorali.bilivideo.com", text: $draft)
            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).onSubmit(commit)
        if let normalized {
            LabeledContent(hostLabel, value: normalized).font(.caption).foregroundStyle(.secondary)
        } else if !isEmpty {
            MineSettingsLabel("Host 格式无效").font(.caption).foregroundStyle(.orange)
        }
        Button(action: commit) { MineSettingsLabel(isEmpty ? clearTitle : saveTitle) }
            .disabled(!isEmpty && normalized == nil)
    }

    private func commit() {
        if let accepted = libraryStore.applyPlaybackCustomCDNHostDraft(draft) { draft = accepted }
    }
}

@MainActor final class PlaybackCDNSelectionViewModel: ObservableObject {
    @Published var probeScope: PlaybackCDNProbeScope = .domestic
    @Published var isProbing = false
    @Published var completedCount = 0
    @Published var totalCount = 0
    private var liveRunKey: String?
    @Published private(set) var liveResultsByPreference: [PlaybackCDNPreference: PlaybackCDNProbeResult] = [:]
    @Published var probeMessage: String?
    @Published var customHostDraft = ""
    private var probeTask: Task<Void, Never>?
    deinit { probeTask?.cancel() }
    func syncInitialState(from libraryStore: LibraryStore) {
        customHostDraft = libraryStore.playbackCustomCDNHost ?? ""
    }
    func resetForChangedContext(_ libraryStore: LibraryStore) {
        guard let liveRunKey, liveRunKey != libraryStore.playbackCDNProbeRunKey else { return }
        stopProbe()
        self.liveRunKey = nil
        liveResultsByPreference.removeAll()
        completedCount = 0
        totalCount = 0
        probeMessage = "网络、协议或自定义 CDN 已改变，请重新测速。"
    }
    func startProbe(libraryStore: LibraryStore, api: BiliAPIClient) {
        guard !isProbing else { return }
        let resolved = libraryStore.resolvedPlaybackCDNProbeVideo
        let contextKey = libraryStore.playbackCDNProbeRunKey
        let addressFamilyPreference = libraryStore.playbackNetworkAddressFamilyPreference
        let scope = probeScope
        let candidates = scope.candidates
        isProbing = true
        completedCount = 0
        totalCount = candidates.count
        liveRunKey = contextKey
        liveResultsByPreference.removeAll(keepingCapacity: true)
        probeMessage =
            resolved.isFallbackSample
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
                    video: resolved.video, addressFamilyPreference: addressFamilyPreference, scope: scope,
                    depth: .fullThroughput,
                    onProgress: { [weak self, weak libraryStore] result in
                        await MainActor.run {
                            guard let self, !Task.isCancelled, contextKey == libraryStore?.playbackCDNProbeRunKey else {
                                return
                            }
                            self.liveResultsByPreference[result.preference] = result
                            self.completedCount = min(self.completedCount + 1, self.totalCount)
                        }
                    }, fetchPlayURL: { video in try await api.fetchPlayURLUncached(bvid: video.bvid, cid: video.cid) })
                try Task.checkCancellation()
                guard let self, let libraryStore else { return }
                guard contextKey == libraryStore.playbackCDNProbeRunKey else {
                    self.probeMessage = "网络、协议或自定义 CDN 已改变，请重新测速。"
                    return
                }
                for result in snapshot.results { self.liveResultsByPreference[result.preference] = result }
                let merged = self.mergedSnapshot(
                    from: snapshot, existing: libraryStore.playbackCDNProbeSnapshotForCurrentContext)
                libraryStore.setPlaybackCDNProbeSnapshot(merged)
                if let recommended = merged.recommendedPreference, let best = merged.result(for: recommended) {
                    let sourceText = resolved.isFallbackSample ? "公开样本" : "最近观看视频"
                    self.probeMessage = "已完成（\(sourceText)）：最快 \(recommended.title)（\(best.formattedMetricsSummary)）"
                } else {
                    self.probeMessage = "测速完成，未发现可用线路，已保留当前设置。"
                }
            } catch { if let self, !Task.isCancelled { self.probeMessage = "测速未完成：\(error.localizedDescription)" } }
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
    func result(for preference: PlaybackCDNPreference, libraryStore: LibraryStore) -> PlaybackCDNProbeResult? {
        if liveRunKey == libraryStore.playbackCDNProbeRunKey, let result = liveResultsByPreference[preference] {
            return result
        }
        return libraryStore.playbackCDNProbeSnapshotForCurrentContext?.result(for: preference)
    }
    func fastestActionableResult(libraryStore: LibraryStore) -> PlaybackCDNProbeResult? {
        PlaybackCDNProbeService.mergedResults(
            libraryStore.playbackCDNProbeSnapshotForCurrentContext?.results ?? [],
            updates: (liveRunKey == libraryStore.playbackCDNProbeRunKey ? liveResultsByPreference : [:]).values
        ).first(where: \.isActionableForPlaybackRecommendation)
    }
    private func mergedSnapshot(from fresh: PlaybackCDNProbeSnapshot, existing: PlaybackCDNProbeSnapshot?)
        -> PlaybackCDNProbeSnapshot
    {
        guard let existing else { return fresh }
        let sorted = PlaybackCDNProbeService.mergedResults(existing.results, updates: fresh.results)
        return PlaybackCDNProbeSnapshot(
            probedAt: fresh.probedAt,
            recommendedPreference: sorted.first(where: \.isActionableForPlaybackRecommendation)?.preference,
            results: sorted)
    }
}

nonisolated enum PlaybackCDNStatusVisualPolicy {
    struct StatusIndicator: Equatable {
        let systemImage: String
        let accessibilityState: String
    }
    static func indicator(
        didSucceed: Bool, isThrottledThroughput: Bool, isWeakReference: Bool, isCandidateCompatible: Bool
    ) -> StatusIndicator {
        if didSucceed {
            if isThrottledThroughput {
                return StatusIndicator(systemImage: "tortoise.fill", accessibilityState: "带宽偏低")
            }
            if isWeakReference {
                return StatusIndicator(systemImage: "info.circle", accessibilityState: "弱参考")
            }
            return StatusIndicator(systemImage: "checkmark.circle.fill", accessibilityState: "线路畅通")
        }
        return isCandidateCompatible
            ? StatusIndicator(systemImage: "minus.circle", accessibilityState: "暂未测速")
            : StatusIndicator(systemImage: "exclamationmark.triangle.fill", accessibilityState: "线路异常")
    }
}

struct PlaybackCDNSelectionSettingsView: View {
    let libraryStore: LibraryStore
    let api: BiliAPIClient
    @StateObject private var viewModel = PlaybackCDNSelectionViewModel()
    var body: some View {
        List {
            probeControlSection
            ForEach([PlaybackCDNGroup.smart, .domestic, .overseas], id: \.title) { group in
                Section {
                    ForEach(PlaybackCDNPreference.preferences(in: group)) { cdnRow(for: $0) }
                } header: {
                    MineSettingsSectionHeader(group.title, info: group.footer)
                }
            }
            customSection
            Section("音频线路") {
                MineSettingsToggle(
                    "音频不跟随手动 CDN", info: "音频改用接口下发的纯净备用镜像，可减少部分视频无声或 403。", get: { libraryStore.prefersBackupAudioURL },
                    set: { libraryStore.setPrefersBackupAudioURL($0) })
            }
        }.tint(libraryStore.appTintColor).listStyle(.insetGrouped).standardPageHorizontalContentMargins()
            .nativeTopScrollEdgeEffect().visibleInlineNavigationTitle("播放线路与 CDN").task {
                viewModel.syncInitialState(from: libraryStore)
            }.onChange(of: libraryStore.playbackCustomCDNHost) { _, host in viewModel.customHostDraft = host ?? "" }
            .onChange(of: libraryStore.playbackCDNProbeRunKey) { _, _ in viewModel.resetForChangedContext(libraryStore) }
            .onDisappear { viewModel.stopProbe() }
    }
    private var probeControlSection: some View {
        Section {
            HStack(spacing: 8) {
                MineSettingsLabel("当前生效")
                Spacer(minLength: 8)
                Text(activeSelectionSummary).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(
                    .trailing
                ).lineLimit(2)
            }
            if let avoidanceDescription = libraryStore.activePlaybackCDNAvoidanceDescription {
                Label(
                    "临时避让：\(avoidanceDescription)",
                    systemImage: "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90"
                ).font(.caption).foregroundStyle(.orange)
            }
            Picker("测速范围", selection: $viewModel.probeScope) {
                ForEach(PlaybackCDNProbeScope.allCases) { scope in Text(scope.title).tag(scope) }
            }.pickerStyle(.segmented).disabled(viewModel.isProbing)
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
                            : "一键测速（\(viewModel.probeScope.title)）")
                    Spacer()
                    if viewModel.isProbing { ProgressView().controlSize(.small) }
                }
            }
            if let fastest = viewModel.fastestActionableResult(libraryStore: libraryStore),
                fastest.preference != libraryStore.playbackCDNPreference
            {
                Button {
                    libraryStore.setPlaybackCDNPreference(fastest.preference)
                } label: {
                    HStack(spacing: 8) {
                        MineSettingsLabel("切到最快：\(fastest.preference.title)")
                        Spacer(minLength: 8)
                        Text(fastest.formattedMetricsSummary).font(.caption.monospacedDigit()).foregroundStyle(.green)
                    }
                }
            }
            if let message = viewModel.probeMessage { Text(message).font(.caption).foregroundStyle(.secondary) }
        } header: {
            MineSettingsSectionHeader(
                "CDN 测速", info: "测速通过拉取轻量真实视频分段（Wi-Fi 512 KB / 蜂窝 256 KB）同时评估延迟与真实吞吐，点击下方任意线路即可直接切换。")
        }
    }
    private var customSection: some View {
        Section {
            if PlaybackCDNPreference.custom.isManualHost { cdnRow(for: .custom) }
            PlaybackCustomCDNHostFields(
                draft: $viewModel.customHostDraft, libraryStore: libraryStore, hostLabel: "规范 Host",
                saveTitle: "保存并启用自定义 CDN", clearTitle: "清除自定义 CDN")
        } header: {
            MineSettingsSectionHeader(PlaybackCDNGroup.custom.title, info: PlaybackCDNGroup.custom.footer)
        }
    }
    private func cdnRow(for preference: PlaybackCDNPreference) -> some View {
        let isSelected = libraryStore.playbackCDNPreference == preference
        let result = viewModel.result(for: preference, libraryStore: libraryStore)
        let isPending =
            viewModel.isProbing && viewModel.probeScope.candidates.contains(preference)
            && viewModel.liveResultsByPreference[preference] == nil
        let indicator = result.map {
            PlaybackCDNStatusVisualPolicy.indicator(
                didSucceed: $0.didSucceed, isThrottledThroughput: $0.isThrottledThroughput,
                isWeakReference: $0.isWeakReference, isCandidateCompatible: $0.isCandidateCompatible)
        }
        return Button {
            libraryStore.setPlaybackCDNPreference(preference)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(preference.title).foregroundStyle(.primary).lineLimit(1)
                        if libraryStore.playbackCDNPreference == .automatic,
                            libraryStore.automaticPlaybackCDNRecommendation == preference
                        {
                            Text("当前优选").font(.caption2.weight(.medium)).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(libraryStore.appTintColor.opacity(0.14), in: Capsule()).foregroundStyle(
                                    libraryStore.appTintColor)
                        }
                    }
                    if let subtitle = rowSubtitle(for: preference, result: result) {
                        Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                if isPending {
                    ProgressView().controlSize(.small)
                } else if preference == .automatic, let recommended = libraryStore.automaticPlaybackCDNRecommendation,
                    let recommendedResult = viewModel.result(for: recommended, libraryStore: libraryStore)
                {
                    Text(recommendedResult.formattedMetricsSummary).font(.caption.monospacedDigit()).foregroundStyle(
                        .secondary
                    ).lineLimit(1)
                } else if let result, preference.isManualHost {
                    HStack(spacing: 4) {
                        if let indicator {
                            Image(systemName: indicator.systemImage).font(.caption2.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        Text(result.formattedMetricsSummary).font(.caption.monospacedDigit()).lineLimit(1)
                    }.foregroundStyle(metricColor(for: result))
                }
                if isSelected {
                    Image(systemName: "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(
                        libraryStore.appTintColor
                    ).accessibilityHidden(true)
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel(preference.title)
            .accessibilityValue(cdnAccessibilityValue(preference: preference, result: result, indicator: indicator, isSelected: isSelected))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
    private func cdnAccessibilityValue(
        preference: PlaybackCDNPreference, result: PlaybackCDNProbeResult?,
        indicator: PlaybackCDNStatusVisualPolicy.StatusIndicator?, isSelected: Bool
    ) -> String {
        var parts = [String]()
        if isSelected { parts.append("已选中") }
        if let indicator { parts.append(indicator.accessibilityState) }
        if let result, preference.isManualHost { parts.append(result.formattedMetricsSummary) }
        return parts.joined(separator: "，")
    }
    private func rowSubtitle(for preference: PlaybackCDNPreference, result: PlaybackCDNProbeResult?) -> String? {
        guard let host = preference.host else { return preference.detail }
        if let result, !result.didSucceed, !result.isCandidateCompatible {
            return "\(host) · \(result.userFacingStatus)"
        }
        if let result, result.isThrottledThroughput { return "\(host) · 带宽偏低" }
        return host
    }
    private func metricColor(for result: PlaybackCDNProbeResult) -> Color {
        if result.didSucceed {
            return result.isThrottledThroughput ? .orange : (result.isWeakReference ? .secondary : .green)
        }
        return result.isCandidateCompatible ? .secondary : .orange
    }
    private var activeSelectionSummary: String {
        if libraryStore.playbackCDNPreference == .automatic {
            guard let recommended = libraryStore.automaticPlaybackCDNRecommendation else { return "自动选择（自动避开 PCDN）" }
            if let result = viewModel.result(for: recommended, libraryStore: libraryStore) {
                return "自动 · \(recommended.title)（\(result.formattedMetricsSummary)）"
            }
            return "自动 · \(recommended.title)"
        }
        let preference = libraryStore.playbackCDNPreference
        if let result = viewModel.result(for: preference, libraryStore: libraryStore), result.didSucceed {
            return "\(preference.title)（\(result.formattedMetricsSummary)）"
        }
        return preference.title
    }
}

struct VideoCodecSelectionSettingsView: View {
    let libraryStore: LibraryStore
    @State private var codecOrder: [VideoCodecFamily]
    init(libraryStore: LibraryStore) {
        self.libraryStore = libraryStore
        _codecOrder = State(initialValue: libraryStore.videoCodecPreference.codecOrder)
    }
    var body: some View {
        List {
            Section {
                ForEach(codecOrder) { codec in MineSettingsLabel(codec.title) }.onMove { offsets, destination in
                    codecOrder.move(fromOffsets: offsets, toOffset: destination)
                    commit()
                }
            } header: {
                MineSettingsSectionHeader("自动选择顺序", info: "从上到下尝试；视频没有前一种编码时，自动使用下一种。长按右侧拖动排序。")
            }
            Section {
                ForEach(VideoCodecFamily.configurableCases) { codec in
                    MineSettingsToggle(
                        codec.title, info: codec.detail, get: { codecOrder.contains(codec) },
                        set: { isEnabled in
                            if isEnabled {
                                guard !codecOrder.contains(codec) else { return }
                                codecOrder.append(codec)
                            } else {
                                guard codecOrder.count > 1 else { return }
                                codecOrder.removeAll { $0 == codec }
                            }
                            commit()
                        }
                    ).disabled(
                        !codec.isAvailableOnCurrentDevice || (codecOrder.count == 1 && codecOrder.contains(codec)))
                }
            } header: {
                MineSettingsSectionHeader("启用编码", info: "关闭后不会请求或选择该编码。为保证视频可以播放，至少需要保留一种。")
            }
        }.environment(\.editMode, .constant(.active)).tint(libraryStore.appTintColor).listStyle(.insetGrouped)
            .standardPageHorizontalContentMargins().nativeTopScrollEdgeEffect().visibleInlineNavigationTitle("视频编码偏好")
            .onChange(
                of: libraryStore.videoCodecPreference
            ) {
                _, preference in if preference.codecOrder != codecOrder { codecOrder = preference.codecOrder }
            }
    }
    private func commit() { libraryStore.setVideoCodecPreference(VideoCodecPreference(codecOrder: codecOrder)) }
}

struct PlaybackPerformanceTestVideo: Identifiable {
    let bvid, title: String
    var id: String { bvid }
    var seedVideo: VideoItem {
        VideoItem(
            bvid: bvid, aid: nil, title: title, pic: nil, desc: nil, duration: nil, pubdate: nil, owner: nil, stat: nil,
            cid: nil, pages: nil, dimension: nil)
    }
    static let fixedSamples = [
        PlaybackPerformanceTestVideo(bvid: "BV1RL3F6HErM", title: "为什么骁龙是安卓首选？骁龙发展史"),
        PlaybackPerformanceTestVideo(bvid: "BV1vd316QEP4", title: "李奇：我45°角仰望天空，你TM骗走我十块钱！"),
        PlaybackPerformanceTestVideo(bvid: "BV1Aw3o6bE48", title: "最癫的外壳，最狠的内核！《年会不能停！2》"),
        PlaybackPerformanceTestVideo(bvid: "BV1WwuZ68Ey6", title: "中国企业都干到全球第一了，为什么工薪族还在给网贷打工？"),
        PlaybackPerformanceTestVideo(bvid: "BV1dsut6wEBn", title: "搞笑解说《顶级魅魔罗子君》"),
    ]
}

struct PlaybackPerformanceTestVideoView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    let testVideo: PlaybackPerformanceTestVideo
    @State private var isReady = false
    var body: some View {
        Group {
            if isReady {
                VideoDetailView(seedVideo: testVideo.seedVideo, playbackOptions: .performanceTest)
            } else {
                ZStack {
                    Color.black.ignoresSafeArea()
                    ProgressView("正在清理测试缓存").tint(.white).foregroundStyle(.white)
                }
            }
        }.toolbar(.hidden, for: .navigationBar).task {
            guard !isReady else { return }
            await ResourceCacheCenter.clearPlaybackPerformanceTestCache(
                bvid: testVideo.bvid, mediaURLs: [], api: dependencies.api)
            guard !Task.isCancelled else { return }
            PlayerMetricsLog.record(
                .routeOpen, metricsID: testVideo.bvid, title: testVideo.title, message: "performanceTest coldStart")
            isReady = true
        }
    }
}

struct SponsorBlockSettingsView: View {
    let libraryStore: LibraryStore
    @State private var customServerDraft = ""
    @State private var serverInputMessage: String?
    @State private var isTestingServer = false
    @State private var serverStatus: SponsorBlockServerStatus?
    @State private var cacheClearedMessage: String?

    var body: some View {
        Form {
            Section {
                MineSettingsToggle(
                    "开启空降助手", info: "自动跳过视频中的恰饭、推广、片头、片尾或三连提醒片段。",
                    get: { libraryStore.sponsorBlockEnabled }, set: { libraryStore.setSponsorBlockEnabled($0) }
                ).accessibilityIdentifier("mine.sponsorBlock.enabled")
                if libraryStore.sponsorBlockEnabled {
                    MineSettingsMenuPicker(
                        "数据源模式", get: { libraryStore.sponsorBlockDataSourceMode },
                        set: { libraryStore.setSponsorBlockDataSourceMode($0) }
                    ) {
                        ForEach(SponsorBlockDataSourceMode.allCases) { mode in
                            MineSettingsLabel(mode.title).tag(mode)
                        }
                    }
                }
            } footer: {
                if libraryStore.sponsorBlockEnabled {
                    Text(libraryStore.sponsorBlockDataSourceMode.subtitle)
                }
            }

            if libraryStore.sponsorBlockEnabled && libraryStore.sponsorBlockDataSourceMode != .localOnly {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("当前主服务器")
                        Text(libraryStore.sponsorBlockConfig.resolvedServerURL.absoluteString)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    TextField("自定义服务器地址（留空使用默认）", text: $customServerDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.done)
                        .onSubmit { saveCustomServerURL() }
                    Button("保存服务器地址") { saveCustomServerURL() }
                    if libraryStore.sponsorBlockConfig.usesCustomServer {
                        Button("恢复默认服务器", role: .destructive) {
                            customServerDraft = ""
                            libraryStore.setSponsorBlockServerURL("")
                            serverInputMessage = "已恢复默认服务器（bsb.prts.cc）"
                            serverStatus = nil
                        }
                    }
                    if let serverInputMessage {
                        Text(serverInputMessage).font(.footnote).foregroundStyle(.secondary)
                    }
                    Button {
                        testServerConnectivity()
                    } label: {
                        HStack {
                            MineSettingsLabel(isTestingServer ? "正在测试连通性..." : "测试服务器连通性")
                            Spacer()
                            if isTestingServer { ProgressView() }
                        }
                    }.disabled(isTestingServer)
                    if let serverStatus {
                        Text(serverStatus.message)
                            .font(.footnote)
                            .foregroundStyle(serverStatus.reachable ? .green : .red)
                    }
                    Button("清除片段缓存") {
                        SponsorBlockService.shared.clearCache()
                        cacheClearedMessage = "已清除本地空降片段缓存"
                    }
                    if let cacheClearedMessage {
                        Text(cacheClearedMessage).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    MineSettingsSectionHeader("远程社区服务器")
                } footer: {
                    Text("默认使用 bsb.prts.cc，异常时自动切换至备用服务器 bsb.mugendaimewtype.com。")
                }
            }

            if libraryStore.sponsorBlockEnabled && libraryStore.sponsorBlockDataSourceMode != .remoteOnly {
                Section {
                    MineSettingsToggle(
                        "视频章节 / 看点", get: { libraryStore.sponsorBlockLocalChaptersEnabled },
                        set: { libraryStore.setSponsorBlockLocalChaptersEnabled($0) })
                    MineSettingsToggle(
                        "评论区空降指路", get: { libraryStore.sponsorBlockLocalCommentsEnabled },
                        set: { libraryStore.setSponsorBlockLocalCommentsEnabled($0) })
                    MineSettingsToggle(
                        "弹幕空降信号", get: { libraryStore.sponsorBlockLocalDanmakuEnabled },
                        set: { libraryStore.setSponsorBlockLocalDanmakuEnabled($0) })
                    MineSettingsToggle(
                        "字幕内容识别", get: { libraryStore.sponsorBlockLocalSubtitlesEnabled },
                        set: { libraryStore.setSponsorBlockLocalSubtitlesEnabled($0) })
                } header: {
                    MineSettingsSectionHeader("本地智能识别")
                } footer: {
                    Text("当远程社区暂无数据或仅本地模式时，结合视频章节、高赞/置顶空降评论、弹幕与字幕自动识别并补全片段。")
                }
            }

            if libraryStore.sponsorBlockEnabled {
                Section {
                    ForEach(SponsorBlockCategory.allCases) { category in
                        MineSettingsToggle(
                            category.title, info: category.subtitle,
                            get: { libraryStore.sponsorBlockEnabledCategories.contains(category) },
                            set: { libraryStore.setSponsorBlockCategory(category, isEnabled: $0) })
                    }
                } header: {
                    MineSettingsSectionHeader("自动跳过的片段类别")
                }
            }
        }
        .navigationTitle("空降助手")
        .mineSettingsFormChrome(tint: libraryStore.appTintColor)
        .onAppear { customServerDraft = libraryStore.sponsorBlockServerURL }
        .onChange(of: libraryStore.sponsorBlockServerURL) { _, next in customServerDraft = next }
    }

    private func saveCustomServerURL() {
        let trimmed = customServerDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            libraryStore.setSponsorBlockServerURL("")
            serverInputMessage = "已恢复默认服务器（bsb.prts.cc）"
            serverStatus = nil
            return
        }
        guard let normalized = SponsorBlockServerPolicy.normalizeServerURL(trimmed) else {
            serverInputMessage = "请输入有效的 http:// 或 https:// 服务器地址"
            return
        }
        if !SponsorBlockServerPolicy.isCustomServerURL(normalized.absoluteString) {
            customServerDraft = ""
            libraryStore.setSponsorBlockServerURL("")
            serverInputMessage = "已切换为默认服务器（bsb.prts.cc）"
        } else {
            customServerDraft = normalized.absoluteString
            libraryStore.setSponsorBlockServerURL(normalized.absoluteString)
            serverInputMessage = "已保存：\(normalized.absoluteString)"
        }
        serverStatus = nil
    }

    private func testServerConnectivity() {
        isTestingServer = true
        serverStatus = nil
        let targetURL = libraryStore.sponsorBlockConfig.resolvedServerURL
        Task {
            let status = await SponsorBlockService.shared.checkServerStatus(baseURL: targetURL)
            await MainActor.run {
                serverStatus = status
                isTestingServer = false
            }
        }
    }
}
