import AVKit
import SwiftUI
import UIKit

// MARK: - Native AirPlay Route Picker

struct PlayerAirPlayRoutePickerView: UIViewRepresentable {
    var tintColor: UIColor = .label
    var activeTintColor: UIColor = .systemBlue
    var prioritizesVideoDevices = true
    var onWillBeginPresentingRoutes: (() -> Void)? = nil
    var onDidEndPresentingRoutes: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onWillBeginPresentingRoutes: onWillBeginPresentingRoutes,
            onDidEndPresentingRoutes: onDidEndPresentingRoutes
        )
    }

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = prioritizesVideoDevices
        picker.tintColor = tintColor
        picker.activeTintColor = activeTintColor
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        context.coordinator.onWillBeginPresentingRoutes = onWillBeginPresentingRoutes
        context.coordinator.onDidEndPresentingRoutes = onDidEndPresentingRoutes
        uiView.prioritizesVideoDevices = prioritizesVideoDevices
        uiView.tintColor = tintColor
        uiView.activeTintColor = activeTintColor
        uiView.delegate = context.coordinator
    }

    @MainActor final class Coordinator: NSObject, AVRoutePickerViewDelegate {
        var onWillBeginPresentingRoutes: (() -> Void)?
        var onDidEndPresentingRoutes: (() -> Void)?

        init(
            onWillBeginPresentingRoutes: (() -> Void)?,
            onDidEndPresentingRoutes: (() -> Void)?
        ) {
            self.onWillBeginPresentingRoutes = onWillBeginPresentingRoutes
            self.onDidEndPresentingRoutes = onDidEndPresentingRoutes
        }

        func routePickerViewWillBeginPresentingRoutes(_: AVRoutePickerView) {
            onWillBeginPresentingRoutes?()
        }

        func routePickerViewDidEndPresentingRoutes(_: AVRoutePickerView) {
            onDidEndPresentingRoutes?()
        }
    }
}

// MARK: - Standalone Player Cast Overlay Button

struct PlayerCastOverlayButton: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    @Environment(\.appThemeTintColor) private var appTintColor
    @ObservedObject private var castManager = DLNACastSessionManager.shared
    var diameter: CGFloat? = nil
    var isDisabled = false
    let action: () -> Void

    private var resolvedDiameter: CGFloat {
        diameter ?? metrics.controlHeight
    }

    private var iconSize: CGFloat {
        min(max((resolvedDiameter * 0.41).rounded(.toNearestOrEven), 13), max(metrics.iconSize - 1, 13))
    }

    /// `airplayvideo` has ~0.5pt upward SF Symbol bounding-box shift plus top-heavy
    /// screen rectangle mass over a small bottom triangle; nudging down optically centers it.
    private var opticalVerticalOffset: CGFloat {
        max(0.9, min(resolvedDiameter * 0.03, 1.25))
    }

    var body: some View {
        let isActive = castManager.isAnyCastActive
        let hitInset = max((44 - resolvedDiameter) / 2, 0)
        Button {
            Haptics.light()
            action()
        } label: {
            Image(systemName: "airplayvideo")
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(isActive ? appTintColor : Color.white)
                .offset(y: opticalVerticalOffset)
                .frame(width: resolvedDiameter, height: resolvedDiameter)
        }
        .frame(width: resolvedDiameter, height: resolvedDiameter)
        .fixedSize()
        .buttonStyle(.plain)
        .contentShape(Circle())
        .biliPlayerClearGlass(interactive: true, in: Circle())
        .biliPlayerExpandedHitTarget(horizontal: hitInset, vertical: hitInset)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
        .accessibilityLabel(isActive ? "投屏中" : "投屏")
        .accessibilityHint("轻点打开投屏面板，支持 AirPlay 与局域网 DLNA")
        .accessibilityValue(isActive ? "已连接" : "未连接")
        .accessibilityIdentifier("ui.player.cast.button")
    }
}

// MARK: - Cast Source Descriptor

struct PlayerCastMediaRequest {
    let title: String
    let isLive: Bool
    let currentPlaybackTime: () -> TimeInterval
    let resolveMedia: () async throws -> BiliAPIClient.CastResolvedMedia
    let pauseLocalPlayback: () -> Void
    let ensureAirPlayDirectStream: (() async -> String?)?

    @MainActor
    static func videoDetail(
        detailViewModel: VideoDetailViewModel,
        viewModel: PlayerStateViewModel
    ) -> PlayerCastMediaRequest {
        PlayerCastMediaRequest(
            title: detailViewModel.detail.title,
            isLive: false,
            currentPlaybackTime: { viewModel.playbackClock.currentTime },
            resolveMedia: {
                guard let cid = detailViewModel.selectedCID ?? detailViewModel.detail.cid, cid > 0 else {
                    throw BiliAPIError.emptyPlayURL
                }
                return try await detailViewModel.api.fetchCastPlayURL(
                    bvid: detailViewModel.detail.bvid,
                    aid: detailViewModel.detail.aid,
                    cid: cid,
                    pgcEpisodeID: detailViewModel.detail.pgcEpisodeID,
                    title: detailViewModel.detail.title,
                    preferredQuality: detailViewModel.selectedPlayVariant?.quality,
                    cdnPreference: detailViewModel.libraryStore.effectivePlaybackCDNPreference
                )
            },
            pauseLocalPlayback: { viewModel.pause() },
            ensureAirPlayDirectStream: {
                await viewModel.ensureAirPlayDirectStreamIfNeeded()
            }
        )
    }

    @MainActor
    static func liveRoom(viewModel: LiveRoomViewModel) -> PlayerCastMediaRequest {
        PlayerCastMediaRequest(
            title: viewModel.title.isEmpty ? "直播间 \(viewModel.roomID)" : viewModel.title,
            isLive: true,
            currentPlaybackTime: { 0 },
            resolveMedia: { try viewModel.makeCastResolvedMedia() },
            pauseLocalPlayback: { viewModel.playerViewModel?.pause() },
            ensureAirPlayDirectStream: {
                await viewModel.playerViewModel?.ensureAirPlayDirectStreamIfNeeded()
            }
        )
    }
}

// MARK: - Landscape Standalone Cast Drawer Overlay

struct PlayerCastLandscapeDrawerOverlay: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let request: PlayerCastMediaRequest
    let close: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let panelWidth = min(max(proxy.size.width * 0.40, 320), 392)
            let insets = UIApplication.shared.playbackDetailForegroundKeyWindow?.safeAreaInsets ?? .zero
            ZStack(alignment: .trailing) {
                Color.black.opacity(0.28)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: close)
                panel(width: panelWidth)
                    .padding(.top, max(insets.top, 10))
                    .padding(.bottom, max(insets.bottom, 10))
                    .padding(.trailing, max(insets.right, 10))
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
            }
        }
    }

    private func panel(width: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let usesOpaqueSurface = reduceTransparency || colorSchemeContrast == .increased
        return VStack(spacing: 0) {
            ZStack {
                Text("投屏")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                HStack {
                    Spacer()
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 30, height: 30)
                            .background(Color.white.opacity(0.12), in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("关闭")
                }
            }
            .frame(height: 48)
            .padding(.horizontal, 7)
            Rectangle()
                .fill(Color.white.opacity(usesOpaqueSurface ? 0.22 : 0.10))
                .frame(height: 0.6)
            PlayerCastSheet(
                request: request,
                usesLandscapePanel: true,
                embedsNavigationStack: false,
                onClose: close
            )
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background {
            if usesOpaqueSurface {
                Color(white: 0.11)
            } else {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    Color.black.opacity(0.56)
                }
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                Color.white.opacity(usesOpaqueSurface ? 0.28 : 0.14),
                lineWidth: usesOpaqueSurface ? 1.1 : 0.8
            )
        }
        .shadow(color: .black.opacity(0.42), radius: 22, x: 0, y: 10)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Unified Cast Sheet (AirPlay + LAN DLNA)

struct PlayerCastSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @ObservedObject private var castManager = DLNACastSessionManager.shared
    let request: PlayerCastMediaRequest
    var usesLandscapePanel = false
    var embedsNavigationStack = true
    var usesBelowVideoSheetPresentation = false
    var onClose: (() -> Void)? = nil

    @State private var isResolvingStream = false
    @State private var isPreparingAirPlayStream = false
    @State private var airPlayErrorMessage: String?
    @State private var localFeedbackMessage: String?
    @State private var isShowingManualDeviceAlert = false
    @State private var manualDeviceAddress = ""
    @State private var isAddingManualDevice = false
    @State private var isScrubbingDLNA = false
    @State private var scrubbingSeconds: Double = 0
    @State private var volumeSliderValue: Double = 50

    private func closeSheet() {
        if let onClose { onClose() } else { dismiss() }
    }

    var body: some View {
        Group {
            if usesLandscapePanel {
                landscapeContent
            } else {
                portraitSheetContent
            }
        }
        .onAppear {
            volumeSliderValue = Double(castManager.volume)
            castManager.refreshAirPlayRouteStatus()
            castManager.startDiscovery()
            if castManager.isAirPlayRouteActive {
                prepareAirPlayDirectStreamIfNeeded()
            }
        }
        .onDisappear {
            castManager.stopDiscovery()
        }
        .onChange(of: castManager.isAirPlayRouteActive) { _, isActive in
            if isActive {
                prepareAirPlayDirectStreamIfNeeded()
            } else {
                airPlayErrorMessage = nil
            }
        }
        .onChange(of: castManager.volume) { _, newValue in
            volumeSliderValue = Double(newValue)
        }
        .alert("手动添加 DLNA 设备", isPresented: $isShowingManualDeviceAlert) {
            TextField("例如 http://192.168.1.50:49152/description.xml", text: $manualDeviceAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("添加") {
                addManualDevice()
            }
        } message: {
            Text("输入同一 Wi-Fi 下电视或投影仪的 UPnP/DLNA 描述 XML 地址。")
        }
    }

    private var trailingToolbarActions: some View {
        HStack(spacing: 8) {
            Button {
                manualDeviceAddress = ""
                isShowingManualDeviceAlert = true
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("手动添加 DLNA 设备")
            .accessibilityIdentifier("ui.player.cast.addManual")

            Button {
                Haptics.light()
                castManager.startDiscovery()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .disabled(castManager.isSearching)
            .accessibilityLabel("重新搜索设备")
            .accessibilityIdentifier("ui.player.cast.refresh")
        }
    }

    private var portraitListBody: some View {
        List {
            airPlaySection
            if let activeDevice = castManager.activeDevice {
                activeDLNASection(device: activeDevice)
            }
            dlnaDevicesSection
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder private var portraitSheetContent: some View {
        if embedsNavigationStack {
            let root = NavigationStack {
                portraitListBody
                    .appNativeSheetRootChrome(title: "投屏", onClose: closeSheet) {
                        trailingToolbarActions
                    }
            }
            if usesBelowVideoSheetPresentation {
                root.softTopScrollEdgeContainer()
            } else {
                root.appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
            }
        } else {
            portraitListBody
                .navigationTitle("投屏")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        trailingToolbarActions
                    }
                }
        }
    }

    private var landscapeContent: some View {
        ScrollView {
            VStack(spacing: 12) {
                landscapeAirPlayCard
                if let activeDevice = castManager.activeDevice {
                    landscapeActiveDLNACard(device: activeDevice)
                }
                landscapeDLNADevicesCard
            }
            .padding(12)
        }
    }

    // MARK: - Portrait Sections

    private var airPlaySection: some View {
        Section {
            HStack(spacing: 12) {
                if isPreparingAirPlayStream {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 28)
                } else {
                    Image(systemName: "airplayvideo")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(castManager.isAirPlayRouteActive ? appTintColor : .secondary)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("隔空播放（AirPlay）")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(airPlayStatusSubtitle)
                        .font(.caption)
                        .foregroundStyle(airPlayErrorMessage != nil ? .orange : .secondary)
                }
                Spacer(minLength: 8)
                PlayerAirPlayRoutePickerView(
                    tintColor: UIColor(appTintColor),
                    activeTintColor: UIColor(appTintColor),
                    prioritizesVideoDevices: true,
                    onWillBeginPresentingRoutes: {
                        prepareAirPlayDirectStreamIfNeeded()
                    },
                    onDidEndPresentingRoutes: {
                        castManager.refreshAirPlayRouteStatus()
                        if castManager.isAirPlayRouteActive {
                            prepareAirPlayDirectStreamIfNeeded()
                        }
                    }
                )
                .frame(width: 44, height: 44)
                .accessibilityIdentifier("ui.player.cast.airPlayPicker")
            }
        } header: {
            Text("Apple 隔空播放")
        }
    }

    private func activeDLNASection(device: DLNADevice) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "tv.fill")
                        .foregroundStyle(appTintColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.friendlyName)
                            .font(.subheadline.weight(.semibold))
                        Text(castManager.transportState.displayTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("退出投屏", role: .destructive) {
                        Task { await castManager.disconnect(stopRemote: true) }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("ui.player.cast.disconnect")
                }

                if !castManager.isCastLive, let pos = castManager.positionInfo, pos.duration > 0 {
                    VStack(spacing: 4) {
                        Slider(
                            value: Binding(
                                get: { isScrubbingDLNA ? scrubbingSeconds : pos.relativeTime },
                                set: { scrubbingSeconds = $0 }
                            ),
                            in: 0...max(pos.duration, 1)
                        ) { editing in
                            isScrubbingDLNA = editing
                            if !editing {
                                Task { await castManager.seek(to: scrubbingSeconds) }
                            }
                        }
                        .tint(appTintColor)
                        HStack {
                            Text(DLNACastingProtocolHelpers.formatDLNATime(isScrubbingDLNA ? scrubbingSeconds : pos.relativeTime))
                            Spacer()
                            Text(DLNACastingProtocolHelpers.formatDLNATime(pos.duration))
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 16) {
                    if !castManager.isCastLive {
                        Button {
                            Task { await castManager.seek(by: -15) }
                        } label: {
                            Image(systemName: "gobackward.15")
                                .font(.title3)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("快退 15 秒")
                    }

                    Spacer()

                    Button {
                        Task { await castManager.togglePlayPause() }
                    } label: {
                        Image(systemName: castManager.transportState == .playing ? "pause.circle.fill" : "play.circle.fill")
                            .font(.largeTitle)
                            .foregroundStyle(appTintColor)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(castManager.transportState == .playing ? "暂停投屏" : "继续投屏")

                    Spacer()

                    if !castManager.isCastLive {
                        Button {
                            Task { await castManager.seek(by: 15) }
                        } label: {
                            Image(systemName: "goforward.15")
                                .font(.title3)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("快进 15 秒")
                    }
                }

                if device.renderingControlURL != nil {
                    HStack(spacing: 10) {
                        Image(systemName: "speaker.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: $volumeSliderValue, in: 0...100, step: 1) { editing in
                            if !editing {
                                Task { await castManager.setVolume(Int(volumeSliderValue.rounded())) }
                            }
                        }
                        .tint(appTintColor)
                        Text("\(Int(volumeSliderValue.rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 38, alignment: .trailing)
                    }
                }

                Toggle(isOn: Binding(
                    get: { castManager.usesLocalProxy },
                    set: { _ in Task { await castManager.toggleLocalProxyAndRecast() } }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("局域网中转代理")
                            .font(.subheadline)
                        Text("电视报 403 或无法播放时开启，由手机注入防盗链请求头中转")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(appTintColor)
            }
            .padding(.vertical, 4)
        } header: {
            Text("当前 DLNA 投屏控制")
        }
    }

    private var dlnaDevicesSection: some View {
        Section {
            if let feedback = localFeedbackMessage ?? castManager.statusMessage {
                HStack(spacing: 8) {
                    if isResolvingStream || castManager.isConnecting || isAddingManualDevice {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "info.circle").foregroundStyle(.secondary)
                    }
                    Text(feedback)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if castManager.devices.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if castManager.isSearching {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("正在搜索同一 Wi-Fi 下的 DLNA 设备…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text(castManager.searchErrorMessage ?? "未发现可用的局域网 DLNA 设备")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("请确保手机与电视/投影仪连接同一 Wi-Fi 并开启电视端的 DLNA / 投屏服务，也可点击右上角「+」手动输入设备描述地址。")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 4)
            } else {
                ForEach(castManager.devices) { device in
                    let isActive = castManager.activeDevice?.id == device.id
                    Button {
                        castToDLNADevice(device)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "tv")
                                .foregroundStyle(isActive ? appTintColor : .secondary)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(device.friendlyName)
                                    .foregroundStyle(isActive ? appTintColor : .primary)
                                Text(device.subtitleText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            if isActive {
                                Image(systemName: "checkmark")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(appTintColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .disabled(isResolvingStream || castManager.isConnecting)
                }
            }
        } header: {
            HStack {
                Text("局域网 DLNA 设备")
                Spacer()
                if castManager.isSearching && !castManager.devices.isEmpty {
                    ProgressView().controlSize(.mini)
                }
            }
        }
    }

    // MARK: - Landscape Panel Cards

    private var landscapeAirPlayCard: some View {
        HStack(spacing: 10) {
            if isPreparingAirPlayStream {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 22)
            } else {
                Image(systemName: "airplayvideo")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(castManager.isAirPlayRouteActive ? appTintColor : .secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("隔空播放（AirPlay）").font(.subheadline.weight(.medium))
                Text(airPlayStatusSubtitle)
                    .font(.caption)
                    .foregroundStyle(airPlayErrorMessage != nil ? .orange : .secondary)
            }
            Spacer(minLength: 8)
            PlayerAirPlayRoutePickerView(
                tintColor: .white,
                activeTintColor: UIColor(appTintColor),
                prioritizesVideoDevices: true,
                onWillBeginPresentingRoutes: {
                    prepareAirPlayDirectStreamIfNeeded()
                },
                onDidEndPresentingRoutes: {
                    castManager.refreshAirPlayRouteStatus()
                    if castManager.isAirPlayRouteActive {
                        prepareAirPlayDirectStreamIfNeeded()
                    }
                }
            )
            .frame(width: 36, height: 36)
        }
        .padding(12)
        .surfaceOnlyLandscapeGlassGroup()
    }

    private func landscapeActiveDLNACard(device: DLNADevice) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.friendlyName).font(.subheadline.weight(.semibold))
                    Text(castManager.transportState.displayTitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("退出", role: .destructive) {
                    Task { await castManager.disconnect(stopRemote: true) }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            HStack(spacing: 16) {
                if !castManager.isCastLive {
                    Button { Task { await castManager.seek(by: -15) } } label: {
                        Image(systemName: "gobackward.15").frame(width: 36, height: 36)
                    }.buttonStyle(.plain)
                }
                Spacer()
                Button { Task { await castManager.togglePlayPause() } } label: {
                    Image(systemName: castManager.transportState == .playing ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title).foregroundStyle(appTintColor)
                }.buttonStyle(.plain)
                Spacer()
                if !castManager.isCastLive {
                    Button { Task { await castManager.seek(by: 15) } } label: {
                        Image(systemName: "goforward.15").frame(width: 36, height: 36)
                    }.buttonStyle(.plain)
                }
            }
            Toggle("局域网中转代理（防 403）", isOn: Binding(
                get: { castManager.usesLocalProxy },
                set: { _ in Task { await castManager.toggleLocalProxyAndRecast() } }
            ))
            .font(.caption)
            .tint(appTintColor)
        }
        .padding(12)
        .surfaceOnlyLandscapeGlassGroup()
    }

    private var landscapeDLNADevicesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("局域网 DLNA 设备").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if castManager.isSearching { ProgressView().controlSize(.mini) }
                Button {
                    manualDeviceAddress = ""
                    isShowingManualDeviceAlert = true
                } label: {
                    Image(systemName: "plus").font(.caption.weight(.semibold))
                }.buttonStyle(.plain)
                Button {
                    Haptics.light()
                    castManager.startDiscovery()
                } label: {
                    Image(systemName: "arrow.clockwise").font(.caption.weight(.semibold))
                }.buttonStyle(.plain).disabled(castManager.isSearching)
            }
            if let feedback = localFeedbackMessage ?? castManager.statusMessage {
                Text(feedback).font(.caption2).foregroundStyle(.secondary)
            }
            if castManager.devices.isEmpty {
                Text(
                    castManager.isSearching
                        ? "正在搜索同一 Wi-Fi 下的设备…"
                        : (castManager.searchErrorMessage ?? "未发现可用 DLNA 设备，可点右上角「+」手动添加")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 6)
            } else {
                ForEach(castManager.devices) { device in
                    let isActive = castManager.activeDevice?.id == device.id
                    SurfaceOnlyLandscapeMenuRow(
                        title: device.friendlyName,
                        subtitle: device.subtitleText,
                        systemImage: "tv",
                        accessory: isActive ? "已连接" : nil,
                        showsChevron: false,
                        isSelected: isActive
                    ) {
                        castToDLNADevice(device)
                    }
                    .disabled(isResolvingStream || castManager.isConnecting)
                }
            }
        }
        .padding(12)
        .surfaceOnlyLandscapeGlassGroup()
    }

    // MARK: - Helpers & Actions

    private var airPlayStatusSubtitle: String {
        if isPreparingAirPlayStream {
            return "正在切换为直连视频流…"
        }
        if let airPlayErrorMessage, !airPlayErrorMessage.isEmpty {
            return "直连视频流获取失败：\(airPlayErrorMessage)"
        }
        if let route = castManager.airPlayRouteName {
            return "已连接：\(route)（直连视频流）"
        }
        return "默认直连视频流，轻点右侧图标选择设备"
    }

    private func prepareAirPlayDirectStreamIfNeeded() {
        guard !isPreparingAirPlayStream, let ensureDirect = request.ensureAirPlayDirectStream else { return }
        isPreparingAirPlayStream = true
        airPlayErrorMessage = nil
        Task { @MainActor in
            defer { isPreparingAirPlayStream = false }
            airPlayErrorMessage = await ensureDirect()
        }
    }

    private func castToDLNADevice(_ device: DLNADevice) {
        guard !isResolvingStream, !castManager.isConnecting else { return }
        isResolvingStream = true
        localFeedbackMessage = "正在获取可投屏视频流…"
        Task { @MainActor in
            defer { isResolvingStream = false }
            do {
                let media = try await request.resolveMedia()
                let currentTime = request.currentPlaybackTime()
                try await castManager.cast(media: media, startTime: currentTime, to: device)
                request.pauseLocalPlayback()
                Haptics.success()
                localFeedbackMessage = "已投屏至 \(device.friendlyName)"
            } catch {
                localFeedbackMessage = error.localizedDescription
            }
        }
    }

    private func addManualDevice() {
        let trimmed = manualDeviceAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isAddingManualDevice = true
        localFeedbackMessage = "正在连接 \(trimmed)…"
        Task { @MainActor in
            defer { isAddingManualDevice = false }
            do {
                let device = try await castManager.addManualDevice(address: trimmed)
                Haptics.success()
                localFeedbackMessage = "已添加设备：\(device.friendlyName)"
            } catch {
                localFeedbackMessage = error.localizedDescription
            }
        }
    }
}
