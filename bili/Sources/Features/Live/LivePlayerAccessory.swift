import SwiftUI

struct LiveRoomStatusBadge: View {
    enum Style {
        case standard
        case onMedia
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isLive: Bool
    var style: Style = .standard
    @State private var isPulsing = false

    var body: some View {
        HStack(spacing: 4) {
            indicatorDot
            Text(isLive ? "直播中" : "未开播")
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, style == .onMedia ? 7 : 6)
        .padding(.vertical, 2)
        .background(backgroundColor, in: Capsule())
        .overlay {
            Capsule().strokeBorder(borderColor, lineWidth: 0.7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isLive ? "直播中" : "未开播")
        .onAppear { updatePulseIfNeeded() }
        .onChange(of: isLive) { _, _ in updatePulseIfNeeded() }
        .onChange(of: reduceMotion) { _, _ in updatePulseIfNeeded() }
    }

    @ViewBuilder private var indicatorDot: some View {
        if isLive {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
                .scaleEffect(isPulsing ? 1.22 : 0.92)
                .opacity(isPulsing ? 0.72 : 1)
                .accessibilityHidden(true)
        } else {
            Circle()
                .strokeBorder(dotColor, lineWidth: 1.25)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
        }
    }

    private var foregroundColor: Color {
        switch (style, isLive) {
        case (.standard, true): Color(uiColor: .systemRed)
        case (.standard, false): .secondary
        case (.onMedia, true): Color(red: 1.0, green: 0.86, blue: 0.86)
        case (.onMedia, false): Color.white.opacity(0.84)
        }
    }

    private var dotColor: Color {
        switch (style, isLive) {
        case (.standard, true): Color(uiColor: .systemRed)
        case (.standard, false): .secondary
        case (.onMedia, true): Color(red: 1.0, green: 0.36, blue: 0.36)
        case (.onMedia, false): Color.white.opacity(0.72)
        }
    }

    private var backgroundColor: Color {
        switch (style, isLive) {
        case (.standard, true): Color(uiColor: .systemRed).opacity(0.14)
        case (.standard, false): Color(.tertiarySystemFill)
        case (.onMedia, true): Color.red.opacity(0.32)
        case (.onMedia, false): Color.white.opacity(0.16)
        }
    }

    private var borderColor: Color {
        switch (style, isLive) {
        case (.standard, true): Color(uiColor: .systemRed).opacity(0.30)
        case (.standard, false): Color.primary.opacity(0.08)
        case (.onMedia, true): Color.red.opacity(0.52)
        case (.onMedia, false): Color.white.opacity(0.24)
        }
    }

    private func updatePulseIfNeeded() {
        guard isLive, !reduceMotion else {
            isPulsing = false
            return
        }
        withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
            isPulsing = true
        }
    }
}

struct LiveRoomToolbarQuickActions: ToolbarContent {
    @ObservedObject var viewModel: LiveRoomViewModel
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .bottomBar) {
            Button {
                viewModel.toggleDanmaku()
            } label: {
                Label(
                    viewModel.isDanmakuEnabled ? "关闭弹幕" : "开启弹幕",
                    systemImage: viewModel.isDanmakuEnabled ? "text.bubble.fill" : "text.bubble")
            }
            .tint(.primary)
            .accessibilityLabel(viewModel.isDanmakuEnabled ? "关闭弹幕" : "开启弹幕")
            .accessibilityIdentifier("ui.live.danmaku")

            if viewModel.roomID > 0, let url = URL(string: "https://live.bilibili.com/\(viewModel.roomID)") {
                ShareLink(item: url, subject: Text(viewModel.title)) {
                    Label("分享直播间", systemImage: "square.and.arrow.up")
                }
                .tint(.primary)
                .accessibilityLabel("分享直播间")
                .accessibilityIdentifier("ui.live.share")
            }

            Button {
                viewModel.isShowingPortraitPlaybackSettings = true
            } label: {
                Label("播放设置", systemImage: "gearshape")
            }
            .tint(.primary)
            .accessibilityLabel("播放设置")
            .accessibilityIdentifier("ui.live.playbackSettings.button")
        }
    }
}

struct LiveRoomToolbarSendDanmakuAction: View {
    let onOpenDanmaku: () -> Void
    var body: some View {
        Button(action: onOpenDanmaku) {
            Image("DanmakuCompose").frame(width: 38, height: 38)
        }
        .accessibilityLabel("发弹幕")
        .accessibilityIdentifier("ui.live.sendDanmaku")
        .tint(.primary)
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
            }.buttonStyle(.plain)
                .disabled(viewModel.isRefreshingLiveEdge)
                .accessibilityLabel(viewModel.isLive ? "刷新到直播最新进度" : "刷新直播状态")
                .accessibilityIdentifier("ui.live.liveEdge")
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
        HStack(spacing: 12) {
            leadingTitlePill(height: capsuleHeight)
            Spacer(minLength: 8)
            HStack(spacing: 10) {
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
        }.frame(maxWidth: metrics.maxChromeWidth ?? .infinity).frame(maxWidth: .infinity, alignment: .center)
            .biliLiquidGlassForeground(shadowOpacity: 0.20)
    }
    @ViewBuilder private func leadingTitlePill(height: CGFloat) -> some View {
        let accessibilityText = viewModel.isLive ? headerText : "未开播，\(headerText)"
        let content = HStack(spacing: 7) {
            if !viewModel.isLive {
                LiveRoomStatusBadge(isLive: false, style: .onMedia)
            }
            Text(headerText)
                .font(.footnote.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(.white.opacity(0.98))
                .lineLimit(1)
                .truncationMode(.tail)
                .shadow(color: .black.opacity(0.40), radius: 2, y: 1)
        }.padding(.leading, viewModel.isLive ? 12 : 8).padding(.trailing, 12).frame(height: height)
        if let onOpenAnchorProfile {
            Button {
                onOpenAnchorProfile(viewModel.anchorOwner)
            } label: {
                content
            }.buttonStyle(.plain)
                .biliPlayerClearGlass(interactive: true, in: Capsule())
                .biliPlayerExpandedHitTarget(metrics: metrics)
                .accessibilityLabel(accessibilityText)
                .accessibilityHint("打开主播主页")
        } else {
            content.biliPlayerClearGlass(interactive: false, in: Capsule())
                .accessibilityElement(children: .combine)
                .accessibilityLabel(accessibilityText)
        }
    }
}
