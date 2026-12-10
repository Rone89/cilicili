import AVKit
import SwiftUI
import UIKit

// MARK: - Native AirPlay Route Picker

struct PlayerAirPlayRoutePickerView: UIViewRepresentable {
    var tintColor: UIColor = .label
    var activeTintColor: UIColor = .systemBlue
    var prioritizesVideoDevices = true

    func makeUIView(context _: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = prioritizesVideoDevices
        picker.tintColor = tintColor
        picker.activeTintColor = activeTintColor
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context _: Context) {
        uiView.prioritizesVideoDevices = prioritizesVideoDevices
        uiView.tintColor = tintColor
        uiView.activeTintColor = activeTintColor
    }
}

// MARK: - Cast Source Descriptor

struct PlayerCastMediaRequest {
    let title: String
    let isLive: Bool
    let currentPlaybackTime: () -> TimeInterval
    let usesLocalHLSBridge: () -> Bool
    let resolveMedia: () async throws -> BiliAPIClient.CastResolvedMedia
    let pauseLocalPlayback: () -> Void
    let switchToAirPlayDirectStream: ((URL, [String: String]) -> Bool)?
}

// MARK: - Unified Cast Sheet (AirPlay + LAN DLNA)

struct PlayerCastSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @ObservedObject private var castManager = DLNACastSessionManager.shared
    let request: PlayerCastMediaRequest
    var usesLandscapePanel = false
    var embedsNavigationStack = true
    var onClose: (() -> Void)? = nil

    @State private var isResolvingStream = false
    @State private var localFeedbackMessage: String?
    @State private var isShowingManualDeviceAlert = false
    @State private var manualDeviceAddress = ""
    @State private var isAddingManualDevice = false
    @State private var isScrubbingDLNA = false
    @State private var scrubbingSeconds: Double = 0
    @State private var volumeSliderValue: Double = 50
    @State private var didSwitchToAirPlayDirect = false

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
        }
        .onDisappear {
            castManager.stopDiscovery()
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

    private var portraitListContent: some View {
        List {
            airPlaySection
            if let activeDevice = castManager.activeDevice {
                activeDLNASection(device: activeDevice)
            }
            dlnaDevicesSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("投屏")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if embedsNavigationStack {
                ToolbarItem(placement: .topBarLeading) {
                    AppSheetCloseButton(action: closeSheet)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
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
        }
    }

    @ViewBuilder private var portraitSheetContent: some View {
        if embedsNavigationStack {
            NavigationStack {
                portraitListContent
                    .toolbarVisibility(.hidden, for: .bottomBar)
            }
            .appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
        } else {
            portraitListContent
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
                Image(systemName: "airplayvideo")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(castManager.isAirPlayRouteActive ? appTintColor : .secondary)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("隔空播放（AirPlay）")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(airPlayStatusSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                PlayerAirPlayRoutePickerView(
                    tintColor: UIColor(appTintColor),
                    activeTintColor: UIColor(appTintColor),
                    prioritizesVideoDevices: true
                )
                .frame(width: 44, height: 44)
                .accessibilityIdentifier("ui.player.cast.airPlayPicker")
            }
            if !request.isLive, request.usesLocalHLSBridge(), request.switchToAirPlayDirectStream != nil {
                Button {
                    prepareAirPlayDirectStream()
                } label: {
                    HStack(spacing: 10) {
                        if isResolvingStream {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: didSwitchToAirPlayDirect ? "checkmark.circle.fill" : "tv.and.mediabox")
                                .foregroundStyle(didSwitchToAirPlayDirect ? appTintColor : .secondary)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(didSwitchToAirPlayDirect ? "已切换为 AirPlay 直连视频流" : "切换为 AirPlay 直连视频流")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            Text("当前使用本地 DASH 桥接，切为单流后 Apple TV 可直接播放画面")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(isResolvingStream)
                .accessibilityIdentifier("ui.player.cast.airPlayDirect")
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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "airplayvideo")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(castManager.isAirPlayRouteActive ? appTintColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("隔空播放（AirPlay）").font(.subheadline.weight(.medium))
                    Text(airPlayStatusSubtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                PlayerAirPlayRoutePickerView(
                    tintColor: .white,
                    activeTintColor: UIColor(appTintColor),
                    prioritizesVideoDevices: true
                )
                .frame(width: 36, height: 36)
            }
            if !request.isLive, request.usesLocalHLSBridge(), request.switchToAirPlayDirectStream != nil {
                Button {
                    prepareAirPlayDirectStream()
                } label: {
                    HStack(spacing: 6) {
                        if isResolvingStream { ProgressView().controlSize(.mini) }
                        Text(didSwitchToAirPlayDirect ? "已切换 AirPlay 直连流" : "切换为 AirPlay 直连视频流")
                            .font(.caption.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(appTintColor)
                .disabled(isResolvingStream)
            }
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
        if let route = castManager.airPlayRouteName {
            return "已连接：\(route)"
        }
        return "轻点右侧图标选择 Apple TV 或隔空播放设备"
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

    private func prepareAirPlayDirectStream() {
        guard !isResolvingStream, let switcher = request.switchToAirPlayDirectStream else { return }
        isResolvingStream = true
        localFeedbackMessage = "正在获取 AirPlay 直连流…"
        Task { @MainActor in
            defer { isResolvingStream = false }
            do {
                let media = try await request.resolveMedia()
                let headers = media.requiresHeaderProxyByDefault ? media.headers : [:]
                if switcher(media.url, headers) {
                    didSwitchToAirPlayDirect = true
                    Haptics.success()
                    localFeedbackMessage = "已切换直连流，请点击上方隔空播放图标投屏"
                } else {
                    localFeedbackMessage = "当前播放器暂无法切换直连流"
                }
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
