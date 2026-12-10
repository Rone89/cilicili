import SwiftUI

struct LiveRoomToolbarQuickActions: ToolbarContent {
    @ObservedObject var viewModel: LiveRoomViewModel
    var body: some ToolbarContent {
        ToolbarItem(placement: .bottomBar) {
            Button {
                viewModel.toggleDanmaku()
            } label: {
                Label(
                    viewModel.isDanmakuEnabled ? "关闭弹幕" : "开启弹幕",
                    systemImage: viewModel.isDanmakuEnabled ? "text.bubble.fill" : "text.bubble")
            }.tint(.primary).accessibilityLabel(viewModel.isDanmakuEnabled ? "关闭弹幕" : "开启弹幕")
                .accessibilityIdentifier("ui.live.danmaku")
        }
        if viewModel.isLive {
            ToolbarItem(placement: .bottomBar) {
                Button(action: viewModel.refreshLiveToLatest) {
                    if viewModel.isRefreshingLiveEdge {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("回到直播", systemImage: "arrow.clockwise")
                    }
                }.tint(.primary).disabled(viewModel.isRefreshingLiveEdge)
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
            Button("播放设置", systemImage: "gear") { viewModel.isShowingPortraitPlaybackSettings = true }
            if viewModel.roomID > 0, let url = URL(string: "https://live.bilibili.com/\(viewModel.roomID)") {
                ShareLink(item: url, subject: Text(viewModel.title)) {
                    Label("分享直播间", systemImage: "square.and.arrow.up")
                }
            }
        } label: {
            Label("直播间更多操作", systemImage: "ellipsis")
        }.tint(.primary).accessibilityLabel("直播间更多操作").accessibilityIdentifier("ui.live.more")
    }
}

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
                capsuleDivider
                routeMenuButton(usesStandaloneGlass: false)
            }.padding(.horizontal, 2).biliPlayerClearGlass(interactive: true, in: Capsule())
                .biliPlayerExpandedHitTarget(metrics: metrics)
        } else if showsQuality {
            qualityMenuButton(usesStandaloneGlass: true)
        } else if showsRoute { routeMenuButton(usesStandaloneGlass: true) }
    }
    private var capsuleDivider: some View {
        Color.white.opacity(0.28).frame(width: 0.5, height: metrics.controlHeight * 0.44)
    }
    private func pillTitle(_ text: String) -> some View {
        Text(text).font(.system(size: metrics.iconSize, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
            .padding(.horizontal, metrics.qualityHorizontalPadding).fixedSize(horizontal: true, vertical: false)
            .frame(minWidth: metrics.controlHeight).frame(height: metrics.controlHeight)
    }
    private func qualityMenuButton(usesStandaloneGlass: Bool) -> some View {
        Menu {
            Picker(
                "画质",
                selection: Binding<Int?>(
                    get: { viewModel.qualityMenuItems.first(where: \.isSelected)?.qn },
                    set: { if let qn = $0 { viewModel.selectQuality(qn: qn) } })
            ) {
                ForEach(viewModel.qualityMenuItems) { item in
                    Text(item.title).tag(Optional(item.qn))
                }
            }
        } label: {
            pillTitle(viewModel.currentQualityTitle ?? "画质")
        }.accessibilityLabel("画质").accessibilityValue(viewModel.currentQualityTitle ?? "")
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
            Picker(
                "线路",
                selection: Binding(
                    get: { viewModel.streamMenuItems.first(where: \.isSelected)?.id },
                    set: { if let id = $0 { viewModel.selectStreamCandidate(id: id) } })
            ) {
                ForEach(viewModel.streamMenuItems) { item in
                    Text(item.title).tag(Optional(item.id))
                }
            }
        } label: {
            pillTitle(shortRouteTitle)
        }.accessibilityLabel("线路").accessibilityValue(viewModel.currentStreamTitle ?? "")
            .modifier(LiveRoomOptionalCapsuleGlassModifier(isEnabled: usesStandaloneGlass, metrics: metrics))
    }
}

private struct LiveRoomOptionalCapsuleGlassModifier: ViewModifier {
    let isEnabled: Bool
    let metrics: PlayerNativeControlMetrics
    @ViewBuilder func body(content: Content) -> some View {
        if isEnabled {
            content.biliPlayerClearGlass(interactive: true, in: Capsule()).biliPlayerExpandedHitTarget(metrics: metrics)
        } else { content }
    }
}

struct LiveRoomTrailingControlsGroup: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    @ObservedObject var viewModel: LiveRoomViewModel
    let isFullscreen: Bool
    let onOpenMoreControls: () -> Void
    private var capsuleDivider: some View {
        Color.white.opacity(0.28).frame(width: 0.5, height: metrics.controlHeight * 0.44)
    }
    private func iconSlot(_ systemImage: String) -> some View {
        Image(systemName: systemImage).font(.system(size: metrics.iconSize, weight: .semibold)).foregroundStyle(.white)
            .frame(width: metrics.controlHeight, height: metrics.controlHeight).contentShape(Rectangle())
    }
    var body: some View {
        HStack(spacing: 2) {
            if isFullscreen {
                Button(action: viewModel.toggleDanmaku) {
                    iconSlot(viewModel.isDanmakuEnabled ? "text.bubble.fill" : "text.bubble")
                }.buttonStyle(.plain).tint(.primary).accessibilityLabel(viewModel.isDanmakuEnabled ? "关闭弹幕" : "开启弹幕")
                capsuleDivider
            }
            Button(action: viewModel.refreshLiveToLatest) {
                Group {
                    if viewModel.isRefreshingLiveEdge {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "arrow.clockwise").font(.system(size: metrics.iconSize, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }.frame(width: metrics.controlHeight, height: metrics.controlHeight).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("刷新到直播最新进度")
            if !isFullscreen {
                capsuleDivider
                Button(action: onOpenMoreControls) {
                    iconSlot("gear")
                }.buttonStyle(.plain).accessibilityLabel("直播播放设置")
                    .accessibilityIdentifier("ui.live.playbackSettings.button")
            }
        }.padding(.horizontal, 2).biliPlayerClearGlass(interactive: true, in: Capsule())
            .biliPlayerExpandedHitTarget(metrics: metrics)
    }
}

struct LiveRoomFullscreenStatusBarView: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    @Environment(\.appThemeTintColor) private var appTintColor
    @ObservedObject var viewModel: LiveRoomViewModel
    let onOpenAnchorProfile: ((VideoOwner) -> Void)?
    var onOpenCast: (() -> Void)? = nil
    private var headerText: String {
        viewModel.title.isEmpty ? viewModel.anchorName : "\(viewModel.anchorName) · \(viewModel.title)"
    }
    var body: some View {
        let capsuleHeight = max(metrics.controlHeight - 6, 30)
        GlassEffectContainer(spacing: metrics.groupSpacing) {
            HStack(spacing: 12) {
                leadingTitlePill(height: capsuleHeight)
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    if let onOpenCast, !viewModel.isLiveListenModeEnabled {
                        PlayerCastOverlayButton(
                            diameter: capsuleHeight,
                            isDisabled: viewModel.streamCandidates.isEmpty,
                            action: onOpenCast
                        )
                    }
                    HStack(spacing: 8) {
                        VideoDetailFullscreenClockStatus()
                        Text("·").font(.system(size: 13, weight: .bold)).foregroundStyle(.white.opacity(0.55))
                        VideoDetailFullscreenBatteryStatus()
                    }.padding(.horizontal, 12).frame(height: capsuleHeight)
                        .biliPlayerClearGlass(interactive: false, in: Capsule())
                        .allowsHitTesting(false)
                }
            }
        }.frame(maxWidth: metrics.maxChromeWidth ?? .infinity).frame(maxWidth: .infinity, alignment: .center)
            .biliLiquidGlassForeground(shadowOpacity: 0.20)
    }
    @ViewBuilder private func leadingTitlePill(height: CGFloat) -> some View {
        let statusLabel = viewModel.isLive ? "直播中" : "未开播"
        let content = HStack(spacing: 7) {
            Circle().fill(viewModel.isLive ? appTintColor : Color.secondary).frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(headerText).font(.system(size: metrics.controlHeight >= 40 ? 14 : 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.98)).lineLimit(1).truncationMode(.tail)
                .shadow(color: .black.opacity(0.40), radius: 2, y: 1)
        }.padding(.horizontal, 12).frame(height: height)
        if let onOpenAnchorProfile {
            Button {
                onOpenAnchorProfile(viewModel.anchorOwner)
            } label: {
                content
            }.buttonStyle(.plain).biliPlayerClearGlass(interactive: true, in: Capsule())
                .accessibilityLabel("\(statusLabel)，\(headerText)")
        } else {
            content.biliPlayerClearGlass(interactive: false, in: Capsule())
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(statusLabel)，\(headerText)")
        }
    }
}
