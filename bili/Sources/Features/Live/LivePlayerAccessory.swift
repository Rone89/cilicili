import SwiftUI

struct LiveRoomToolbarQuickActions: ToolbarContent {
    @ObservedObject var viewModel: LiveRoomViewModel

    var body: some ToolbarContent {
        ToolbarItem(placement: .bottomBar) {
            Button {
                viewModel.toggleDanmaku()
            } label: {
                Image(systemName: viewModel.isDanmakuEnabled ? "text.bubble.fill" : "text.bubble")
            }
            .tint(.primary)
            .accessibilityLabel(viewModel.isDanmakuEnabled ? "关闭弹幕" : "开启弹幕")
            .accessibilityIdentifier("ui.live.danmaku")
        }

        if viewModel.isLive {
            ToolbarItem(placement: .bottomBar) {
                Button(action: viewModel.refreshLiveToLatest) {
                    if viewModel.isRefreshingLiveEdge {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .tint(.primary)
                .disabled(viewModel.isRefreshingLiveEdge)
                .accessibilityLabel(viewModel.isRefreshingLiveEdge ? "正在同步直播" : "回到直播")
                .accessibilityIdentifier("ui.live.liveEdge")
            }
        }
    }
}

struct LiveRoomMoreMenu: View {
    @ObservedObject var viewModel: LiveRoomViewModel

    var body: some View {
        Menu {
            Button("播放设置", systemImage: "gear") {
                viewModel.isShowingPortraitPlaybackSettings = true
            }

            if viewModel.roomID > 0,
               let url = URL(string: "https://live.bilibili.com/\(viewModel.roomID)") {
                ShareLink(item: url, subject: Text(viewModel.title)) {
                    Label("分享直播间", systemImage: "square.and.arrow.up")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .tint(.primary)
        .accessibilityLabel("直播间更多操作")
        .accessibilityIdentifier("ui.live.more")
    }
}

struct LiveRoomPortraitPlaybackSettingsButton: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    @ObservedObject var viewModel: LiveRoomViewModel

    var body: some View {
        Button {
            viewModel.isShowingPortraitPlaybackSettings = true
        } label: {
            Text(viewModel.currentQualityTitle ?? "画质")
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(minHeight: metrics.controlHeight)
        }
        .biliPlayerCompactGlassCapsule(metrics: metrics)
        .accessibilityLabel("播放设置")
        .accessibilityValue(viewModel.currentQualityTitle ?? "")
        .accessibilityIdentifier("ui.live.playbackSettings")
    }
}

struct LivePlayerLiveEdgeButton: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    @ObservedObject var viewModel: LiveRoomViewModel

    var body: some View {
        Button {
            viewModel.refreshLiveToLatest()
        } label: {
            Group {
                if viewModel.isRefreshingLiveEdge {
                    ProgressView()
                        .tint(.white)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: metrics.iconSize, weight: .semibold))
                }
            }
            .frame(width: metrics.controlHeight, height: metrics.controlHeight)
        }
        .biliPlayerCompactGlassCircle(metrics: metrics)
        .accessibilityLabel("刷新到直播最新进度")
    }
}

/// SimpleLive exposes route selection next to refresh and quality. Keeping it
/// in the existing native control row avoids a second fullscreen overlay.
struct LivePlayerSimpleLiveAccessory: View {
    @ObservedObject var viewModel: LiveRoomViewModel

    var body: some View {
        HStack(spacing: 8) {
            LivePlayerLiveEdgeButton(viewModel: viewModel)
            LivePlayerLiveQualityMenu(viewModel: viewModel)
            LivePlayerSimpleLiveRouteMenu(viewModel: viewModel)
        }
    }
}

private struct LivePlayerSimpleLiveRouteMenu: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    @ObservedObject var viewModel: LiveRoomViewModel

    var body: some View {
        if viewModel.hasMultipleStreamCandidates || viewModel.currentStreamTitle != nil {
            Menu {
                ForEach(viewModel.streamMenuItems) { item in
                    Button {
                        viewModel.selectStreamCandidate(id: item.id)
                    } label: {
                        if item.isSelected {
                            Label(item.title, systemImage: "checkmark")
                        } else {
                            Text(item.title)
                        }
                    }
                }
            } label: {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: metrics.iconSize, weight: .semibold))
                    .frame(width: metrics.controlHeight, height: metrics.controlHeight)
            }
            .buttonStyle(.plain)
            .biliPlayerClearGlass(interactive: true, in: Circle())
            .accessibilityLabel("直播线路：\(viewModel.currentStreamTitle ?? "未选择")")
        }
    }
}

struct LivePlayerFullscreenAnchorMenu: View {
    @ObservedObject var viewModel: LiveRoomViewModel
    let onOpenAnchorProfile: ((VideoOwner) -> Void)?

    var body: some View {
        Menu {
            Button(
                viewModel.isFollowingAnchor ? "取消关注" : "关注",
                systemImage: viewModel.isFollowingAnchor ? "person.badge.minus" : "person.badge.plus"
            ) {
                Task { await viewModel.toggleFollowAnchor() }
            }
            .disabled(viewModel.anchorUIDForFollow == nil || viewModel.isMutatingAnchorFollow)

            if let onOpenAnchorProfile {
                Button("进入个人空间", systemImage: "person.crop.circle") {
                    onOpenAnchorProfile(viewModel.anchorOwner)
                }
                .disabled(viewModel.anchorUIDForFollow == nil)
            }
        } label: {
            HStack(spacing: 8) {
                PlaybackDetailOwnerAvatarImage(
                    urlString: viewModel.anchorFace,
                    side: 28,
                    pixelSize: 80,
                    showsShadow: false,
                    showsBorder: true
                )

                VStack(alignment: .leading, spacing: 1) {
                    Text(viewModel.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(viewModel.anchorName)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(1)
                }
                .frame(maxWidth: 210, alignment: .leading)

                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .biliPlayerClearGlass(interactive: true, in: Capsule())
        .biliLiquidGlassForeground()
        .accessibilityLabel("主播菜单")
        .accessibilityValue(viewModel.anchorName)
        .accessibilityIdentifier("ui.live.anchorMenu")
    }
}

/// 播放层只呈现当前画质文字，不额外放入功能图标，减少直播控制行的视觉噪音。
private struct LivePlayerLiveQualityMenu: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    @ObservedObject var viewModel: LiveRoomViewModel

    var body: some View {
        if viewModel.hasMultipleQualities || viewModel.currentQualityTitle != nil {
            Menu {
                ForEach(viewModel.qualityMenuItems) { item in
                    Button {
                        viewModel.selectQuality(qn: item.qn)
                    } label: {
                        if item.isSelected {
                            Label(item.title, systemImage: "checkmark")
                        } else {
                            Text(item.title)
                        }
                    }
                }
            } label: {
                Text(viewModel.currentQualityTitle ?? "画质")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(minHeight: metrics.controlHeight)
            }
            .biliPlayerClearGlass(interactive: true, in: Capsule())
            .accessibilityLabel("直播画质：\(viewModel.currentQualityTitle ?? "未选择")")
        }
    }
}

struct LivePlayerAccessory: View {
    @ObservedObject var viewModel: LiveRoomViewModel
    let usesCompactLayout: Bool

    init(viewModel: LiveRoomViewModel, usesCompactLayout: Bool = false) {
        self.viewModel = viewModel
        self.usesCompactLayout = usesCompactLayout
    }

    var body: some View {
        Group {
            if usesCompactLayout {
                LiveCompactSettingsMenu(viewModel: viewModel)
            } else {
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        LiveQualityMenu(viewModel: viewModel)
                        LiveStreamMenu(viewModel: viewModel)
                        Spacer(minLength: 0)
                        LiveDanmakuToggleButton(viewModel: viewModel)
                        LiveDanmakuDiagnosticsButton(viewModel: viewModel)
                    }
                }
            }
        }
    }
}

struct LivePlayerMoreControlsContent: View {
    @ObservedObject var viewModel: LiveRoomViewModel

    var body: some View {
        Section {
            if viewModel.hasMultipleQualities || viewModel.currentQualityTitle != nil {
                Menu {
                    ForEach(viewModel.qualityMenuItems) { item in
                        Button {
                            viewModel.selectQuality(qn: item.qn)
                        } label: {
                            Label(
                                item.title,
                                systemImage: item.isSelected ? "checkmark" : "slider.horizontal.3"
                            )
                        }
                    }
                } label: {
                    LivePlayerMoreControlsRow(
                        title: "画质",
                        systemImage: "slider.horizontal.3",
                        value: viewModel.currentQualityTitle
                    )
                }
            }

            if viewModel.hasMultipleStreamCandidates || viewModel.currentStreamTitle != nil {
                Menu {
                    ForEach(viewModel.streamMenuItems) { item in
                        Button {
                            viewModel.selectStreamCandidate(id: item.id)
                        } label: {
                            Label(
                                item.title,
                                systemImage: item.isSelected
                                    ? "checkmark"
                                    : "antenna.radiowaves.left.and.right"
                            )
                        }
                    }
                } label: {
                    LivePlayerMoreControlsRow(
                        title: "线路",
                        systemImage: "antenna.radiowaves.left.and.right",
                        value: viewModel.currentStreamTitle
                    )
                }
            }

            if viewModel.playerViewModel != nil {
                Button {
                    viewModel.setBackgroundPlaybackEnabled(!viewModel.isBackgroundPlaybackEnabled)
                } label: {
                    LivePlayerMoreControlsRow(
                        title: "后台播放",
                        systemImage: viewModel.isBackgroundPlaybackEnabled ? "checkmark.circle.fill" : "headphones",
                        value: viewModel.isBackgroundPlaybackEnabled ? "已开启" : "已关闭"
                    )
                }

                Button {
                    viewModel.requestInAppMiniPlayer()
                } label: {
                    LivePlayerMoreControlsRow(
                        title: "应用内小窗",
                        systemImage: "rectangle.inset.bottomright.filled",
                        value: nil
                    )
                }
                .disabled(viewModel.playerViewModel == nil || viewModel.isLiveListenModeEnabled)

                Button {
                    viewModel.toggleLiveListenMode()
                } label: {
                    LivePlayerMoreControlsRow(
                        title: viewModel.isSwitchingLiveListenMode ? "切换中" : "听直播",
                        systemImage: "headphones",
                        value: viewModel.isLiveListenModeEnabled ? "已开启" : nil
                    )
                }
                .disabled(viewModel.isSwitchingLiveListenMode)
            }

            Button {
                viewModel.showLivePlaybackDiagnostics()
            } label: {
                LivePlayerMoreControlsRow(
                    title: "播放诊断",
                    systemImage: "waveform.path.ecg.rectangle",
                    value: nil
                )
            }

            Menu {
                Button {
                    viewModel.toggleDanmaku()
                } label: {
                    Label(
                        viewModel.isDanmakuEnabled ? "关闭弹幕" : "开启弹幕",
                        systemImage: viewModel.isDanmakuEnabled ? "text.bubble.fill" : "text.bubble"
                    )
                }

                Toggle(
                    "竖屏时隐藏弹幕",
                    isOn: Binding(
                        get: { viewModel.danmakuSettings.hidesInPortrait },
                        set: { viewModel.setDanmakuHidesInPortrait($0) }
                    )
                )

                Button {
                    viewModel.toggleLiveDanmakuDiagnostics()
                } label: {
                    Label(
                        viewModel.isLiveDanmakuDiagnosticsEnabled ? "关闭弹幕诊断" : "开启弹幕诊断",
                        systemImage: "waveform.path.ecg"
                    )
                }
            } label: {
                LivePlayerMoreControlsRow(
                    title: "弹幕设置",
                    systemImage: "text.bubble",
                    value: viewModel.isDanmakuEnabled ? "已开启" : "已关闭"
                )
            }
        }
    }
}

private struct LivePlayerMoreControlsRow: View {
    let title: String
    let systemImage: String
    let value: String?

    var body: some View {
        HStack(spacing: 10) {
            Label(title, systemImage: systemImage)

            Spacer(minLength: 12)

            if let value {
                Text(value)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Image(systemName: "chevron.up.chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct LiveCompactSettingsMenu: View {
    @ObservedObject var viewModel: LiveRoomViewModel

    var body: some View {
        Menu {
            if viewModel.hasMultipleQualities || viewModel.currentQualityTitle != nil {
                Menu("画质") {
                    ForEach(viewModel.qualityMenuItems) { item in
                        Button {
                            viewModel.selectQuality(qn: item.qn)
                        } label: {
                            Label(
                                item.title,
                                systemImage: item.isSelected ? "checkmark" : "slider.horizontal.3"
                            )
                        }
                    }
                }
            }

            if viewModel.hasMultipleStreamCandidates || viewModel.currentStreamTitle != nil {
                Menu("线路") {
                    ForEach(viewModel.streamMenuItems) { item in
                        Button {
                            viewModel.selectStreamCandidate(id: item.id)
                        } label: {
                            Label(
                                item.title,
                                systemImage: item.isSelected ? "checkmark" : "antenna.radiowaves.left.and.right"
                            )
                        }
                    }
                }
            }

            Divider()

            if viewModel.playerViewModel != nil {
                Button {
                    viewModel.setBackgroundPlaybackEnabled(!viewModel.isBackgroundPlaybackEnabled)
                } label: {
                    LivePlayerMoreControlsRow(
                        title: "后台播放",
                        systemImage: viewModel.isBackgroundPlaybackEnabled ? "checkmark.circle.fill" : "headphones",
                        value: viewModel.isBackgroundPlaybackEnabled ? "已开启" : "已关闭"
                    )
                }

                Button {
                    viewModel.requestInAppMiniPlayer()
                } label: {
                    LivePlayerMoreControlsRow(
                        title: "应用内小窗",
                        systemImage: "rectangle.inset.bottomright.filled",
                        value: nil
                    )
                }
                .disabled(viewModel.playerViewModel == nil || viewModel.isLiveListenModeEnabled)

                Button {
                    viewModel.toggleLiveListenMode()
                } label: {
                    LivePlayerMoreControlsRow(
                        title: viewModel.isSwitchingLiveListenMode ? "切换中" : "听直播",
                        systemImage: "headphones",
                        value: viewModel.isLiveListenModeEnabled ? "已开启" : nil
                    )
                }
                .disabled(viewModel.isSwitchingLiveListenMode)
            }

            Button {
                viewModel.showLivePlaybackDiagnostics()
            } label: {
                Label("播放诊断", systemImage: "waveform.path.ecg.rectangle")
            }

            Divider()

            Button {
                viewModel.toggleDanmaku()
            } label: {
                Label(
                    viewModel.isDanmakuEnabled ? "关闭弹幕" : "开启弹幕",
                    systemImage: viewModel.isDanmakuEnabled ? "text.bubble.fill" : "text.bubble"
                )
            }

            Toggle(
                "竖屏时隐藏弹幕",
                isOn: Binding(
                    get: { viewModel.danmakuSettings.hidesInPortrait },
                    set: { viewModel.setDanmakuHidesInPortrait($0) }
                )
            )

            Button {
                viewModel.toggleLiveDanmakuDiagnostics()
            } label: {
                Label(
                    viewModel.isLiveDanmakuDiagnosticsEnabled ? "关闭弹幕诊断" : "开启弹幕诊断",
                    systemImage: "waveform.path.ecg"
                )
            }
        } label: {
            Image(systemName: "gear")
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 32, height: 32)
        }
        .biliPlayerGlassButtonStyle()
        .biliLiquidGlassForeground(shadowOpacity: 0.20)
        .accessibilityLabel("直播设置")
    }
}

struct LiveStreamMenu: View {
    @ObservedObject var viewModel: LiveRoomViewModel

    var body: some View {
        if viewModel.hasMultipleStreamCandidates || viewModel.currentStreamTitle != nil {
            Menu {
                ForEach(viewModel.streamMenuItems) { item in
                    Button {
                        viewModel.selectStreamCandidate(id: item.id)
                    } label: {
                        if item.isSelected {
                            Label(item.title, systemImage: "checkmark")
                        } else {
                            Text(item.title)
                        }
                    }
                }
            } label: {
                Label(viewModel.currentStreamTitle ?? "线路", systemImage: "antenna.radiowaves.left.and.right")
                    .font(.caption.weight(.semibold))
                    .labelStyle(.titleAndIcon)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
            .biliPlayerGlassButtonStyle()
            .biliLiquidGlassForeground(shadowOpacity: 0.20)
        }
    }
}

struct LiveQualityMenu: View {
    @ObservedObject var viewModel: LiveRoomViewModel

    var body: some View {
        if viewModel.hasMultipleQualities || viewModel.currentQualityTitle != nil {
            Menu {
                ForEach(viewModel.qualityMenuItems) { item in
                    Button {
                        viewModel.selectQuality(qn: item.qn)
                    } label: {
                        if item.isSelected {
                            Label(item.title, systemImage: "checkmark")
                        } else {
                            Text(item.title)
                        }
                    }
                }
            } label: {
                Label(viewModel.currentQualityTitle ?? "画质", systemImage: "slider.horizontal.3")
                    .font(.caption.weight(.semibold))
                    .labelStyle(.titleAndIcon)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
            .biliPlayerGlassButtonStyle()
            .biliLiquidGlassForeground(shadowOpacity: 0.20)
        }
    }
}

private struct LiveDanmakuToggleButton: View {
    @ObservedObject var viewModel: LiveRoomViewModel

    var body: some View {
        Button {
            viewModel.toggleDanmaku()
        } label: {
            Label(
                viewModel.isDanmakuEnabled ? "弹幕开" : "弹幕关",
                systemImage: viewModel.isDanmakuEnabled ? "text.bubble.fill" : "text.bubble"
            )
            .font(.caption.weight(.semibold))
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .biliPlayerGlassButtonStyle(prominent: viewModel.isDanmakuEnabled)
        .tint(viewModel.isDanmakuEnabled ? .white : .secondary)
        .accessibilityLabel(viewModel.isDanmakuEnabled ? "关闭直播弹幕" : "开启直播弹幕")
    }
}

private struct LiveDanmakuDiagnosticsButton: View {
    @ObservedObject var viewModel: LiveRoomViewModel

    var body: some View {
        Button {
            viewModel.toggleLiveDanmakuDiagnostics()
        } label: {
            Label(
                viewModel.isLiveDanmakuDiagnosticsEnabled ? "诊断开" : "诊断",
                systemImage: "waveform.path.ecg"
            )
            .font(.caption.weight(.semibold))
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .biliPlayerGlassButtonStyle(prominent: viewModel.isLiveDanmakuDiagnosticsEnabled)
        .tint(viewModel.isLiveDanmakuDiagnosticsEnabled ? .white : .secondary)
        .accessibilityLabel(viewModel.isLiveDanmakuDiagnosticsEnabled ? "关闭直播弹幕诊断" : "开启直播弹幕诊断")
    }
}


/// 直播底栏左侧快捷槽位：紧邻播放/暂停按钮，横屏合并“画质 | 线路”为共享液态玻璃胶囊，竖屏展示“画质”胶囊。
struct LiveRoomLeadingMediaControlsGroup: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    @ObservedObject var viewModel: LiveRoomViewModel
    let isFullscreen: Bool

    var body: some View {
        let showsQuality = viewModel.hasMultipleQualities || viewModel.currentQualityTitle != nil
        let showsRoute = isFullscreen && viewModel.hasMultipleStreamCandidates

        if showsQuality && showsRoute {
            HStack(spacing: 2) {
                qualityMenuButton(usesStandaloneGlass: false)

                Color.white.opacity(0.28)
                    .frame(width: 0.5, height: metrics.controlHeight * 0.44)

                routeMenuButton(usesStandaloneGlass: false)
            }
            .padding(.horizontal, 2)
            .biliPlayerClearGlass(interactive: true, in: Capsule())
            .biliPlayerExpandedHitTarget(metrics: metrics)
        } else if showsQuality {
            qualityMenuButton(usesStandaloneGlass: true)
        } else if showsRoute {
            routeMenuButton(usesStandaloneGlass: true)
        }
    }

    private func qualityMenuButton(usesStandaloneGlass: Bool) -> some View {
        Menu {
            ForEach(viewModel.qualityMenuItems) { item in
                Button {
                    viewModel.selectQuality(qn: item.qn)
                } label: {
                    Label(
                        item.title,
                        systemImage: item.isSelected ? "checkmark" : "slider.horizontal.3"
                    )
                }
            }
        } label: {
            Text(viewModel.currentQualityTitle ?? "画质")
                .font(.system(size: metrics.iconSize, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, metrics.qualityHorizontalPadding)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: metrics.controlHeight)
                .frame(height: metrics.controlHeight)
        }
        .accessibilityLabel("画质")
        .accessibilityValue(viewModel.currentQualityTitle ?? "")
        .accessibilityIdentifier("ui.live.playbackSettings")
        .modifier(LiveRoomOptionalCapsuleGlassModifier(isEnabled: usesStandaloneGlass, metrics: metrics))
    }

    private var shortRouteTitle: String {
        guard let full = viewModel.currentStreamTitle, !full.isEmpty else { return "线路" }
        let prefix = full.components(separatedBy: " · ").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? full
        return prefix.isEmpty ? "线路" : prefix
    }

    private func routeMenuButton(usesStandaloneGlass: Bool) -> some View {
        Menu {
            ForEach(viewModel.streamMenuItems) { item in
                Button {
                    viewModel.selectStreamCandidate(id: item.id)
                } label: {
                    Label(
                        item.title,
                        systemImage: item.isSelected
                            ? "checkmark"
                            : "antenna.radiowaves.left.and.right"
                    )
                }
            }
        } label: {
            Text(shortRouteTitle)
                .font(.system(size: metrics.iconSize, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, metrics.qualityHorizontalPadding)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: metrics.controlHeight)
                .frame(height: metrics.controlHeight)
        }
        .accessibilityLabel("线路")
        .accessibilityValue(viewModel.currentStreamTitle ?? "")
        .modifier(LiveRoomOptionalCapsuleGlassModifier(isEnabled: usesStandaloneGlass, metrics: metrics))
    }
}

private struct LiveRoomOptionalCapsuleGlassModifier: ViewModifier {
    let isEnabled: Bool
    let metrics: PlayerNativeControlMetrics

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content
                .biliPlayerClearGlass(interactive: true, in: Capsule())
                .biliPlayerExpandedHitTarget(metrics: metrics)
        } else {
            content
        }
    }
}

/// 直播底栏右侧快捷槽位：紧邻全屏按钮，合并“弹幕开关(全屏) | 刷新最新 | 更多设置”为共享液态玻璃胶囊。
struct LiveRoomTrailingControlsGroup: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    @ObservedObject var viewModel: LiveRoomViewModel
    let isFullscreen: Bool
    let onOpenMoreControls: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            if isFullscreen {
                Button {
                    viewModel.toggleDanmaku()
                } label: {
                    Image(systemName: viewModel.isDanmakuEnabled ? "text.bubble.fill" : "text.bubble")
                        .font(.system(size: metrics.iconSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: metrics.controlHeight, height: metrics.controlHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tint(.primary)
                .accessibilityLabel(viewModel.isDanmakuEnabled ? "关闭弹幕" : "开启弹幕")

                Color.white.opacity(0.28)
                    .frame(width: 0.5, height: metrics.controlHeight * 0.44)
            }

            Button {
                viewModel.refreshLiveToLatest()
            } label: {
                Group {
                    if viewModel.isRefreshingLiveEdge {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: metrics.iconSize, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: metrics.controlHeight, height: metrics.controlHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("刷新到直播最新进度")

            if !isFullscreen {
                Color.white.opacity(0.28)
                    .frame(width: 0.5, height: metrics.controlHeight * 0.44)

                Button(action: onOpenMoreControls) {
                    Image(systemName: "gear")
                        .font(.system(size: metrics.iconSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: metrics.controlHeight, height: metrics.controlHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("直播播放设置")
                .accessibilityIdentifier("ui.live.playbackSettings.button")
            }
        }
        .padding(.horizontal, 2)
        .biliPlayerClearGlass(interactive: true, in: Capsule())
        .biliPlayerExpandedHitTarget(metrics: metrics)
    }
}

/// 直播横屏全屏顶部状态栏：与视频详情页同款 Liquid Glass 胶囊（左侧直播状态+主播/标题，右侧时间·电量）。
struct LiveRoomFullscreenStatusBarView: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    @ObservedObject var viewModel: LiveRoomViewModel
    let onOpenAnchorProfile: ((VideoOwner) -> Void)?

    private var headerText: String {
        if viewModel.title.isEmpty {
            return viewModel.anchorName
        }
        return "\(viewModel.anchorName) · \(viewModel.title)"
    }

    var body: some View {
        let capsuleHeight = max(metrics.controlHeight - 6, 30)
        GlassEffectContainer(spacing: metrics.groupSpacing) {
            HStack(spacing: 12) {
                leadingTitlePill(height: capsuleHeight)

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    VideoDetailFullscreenClockStatus()
                    Text("·")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white.opacity(0.55))
                    VideoDetailFullscreenBatteryStatus()
                }
                .padding(.horizontal, 12)
                .frame(height: capsuleHeight)
                .biliPlayerClearGlass(interactive: false, in: Capsule())
            }
        }
        .frame(maxWidth: metrics.maxChromeWidth ?? .infinity)
        .frame(maxWidth: .infinity, alignment: .center)
        .biliLiquidGlassForeground(shadowOpacity: 0.20)
    }

    @ViewBuilder
    private func leadingTitlePill(height: CGFloat) -> some View {
        let content = HStack(spacing: 7) {
            Circle()
                .fill(viewModel.isLive ? Color.pink : Color.secondary)
                .frame(width: 7, height: 7)
            Text(headerText)
                .font(.system(size: metrics.controlHeight >= 40 ? 14 : 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.98))
                .lineLimit(1)
                .truncationMode(.tail)
                .shadow(color: .black.opacity(0.40), radius: 2, y: 1)
        }
        .padding(.horizontal, 12)
        .frame(height: height)

        if let onOpenAnchorProfile {
            Button {
                onOpenAnchorProfile(viewModel.anchorOwner)
            } label: {
                content
            }
            .buttonStyle(.plain)
            .biliPlayerClearGlass(interactive: true, in: Capsule())
        } else {
            content
                .biliPlayerClearGlass(interactive: false, in: Capsule())
        }
    }
}
