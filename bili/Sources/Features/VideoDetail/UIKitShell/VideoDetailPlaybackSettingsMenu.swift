import Photos
import SwiftUI
import UIKit

enum PlaybackScreenshotSaveResult {
    case saved, noFrame, permissionDenied, failed
    var toastMessage: String {
        switch self {
        case .saved: "已保存截图到相册"
        case .noFrame: "当前暂无可截取画面"
        case .permissionDenied: "请在系统设置中允许保存图片到相册"
        case .failed: "保存截图失败，请稍后重试"
        }
    }
}

enum PlaybackScreenshotSaver {
    @MainActor static func captureAndSave(from player: PlayerStateViewModel?) async -> PlaybackScreenshotSaveResult {
        guard let image = player?.captureCurrentFrameImage() else { return .noFrame }
        return await save(image)
    }
    static func save(_ image: UIImage) async -> PlaybackScreenshotSaveResult {
        let authorized = await requestAddAuthorization()
        guard authorized else { return .permissionDenied }
        let saved = await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges({ PHAssetChangeRequest.creationRequestForAsset(from: image) }) {
                success, _ in continuation.resume(returning: success)
            }
        }
        return saved ? .saved : .failed
    }
    private static func requestAddAuthorization() async -> Bool {
        switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
        case .authorized, .limited: return true
        case .notDetermined:
            let status = await withCheckedContinuation { continuation in
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in continuation.resume(returning: status) }
            }
            return status == .authorized || status == .limited
        case .denied, .restricted: return false
        @unknown default: return false
        }
    }
}

nonisolated enum PlaybackSettingsLayoutPolicy {
    static let quickTileMinHeight: CGFloat = 68
    static let selectorPillMinHeight: CGFloat = 36
    static func quickActionsColumnCount(isAccessibilitySize: Bool) -> Int {
        isAccessibilitySize ? 2 : 4
    }
    static func usesWrappingSpeedLayout(isAccessibilitySize: Bool) -> Bool {
        isAccessibilitySize
    }
    static func toastDurationSeconds(isVoiceOverRunning: Bool, isSwitchControlRunning: Bool) -> TimeInterval {
        (isVoiceOverRunning || isSwitchControlRunning) ? 5.0 : 2.0
    }
}

struct PlaybackSettingsToastBanner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let message: String
    var onDismiss: (() -> Void)? = nil
    var body: some View {
        let content = Text(message).font(.footnote.weight(.medium)).foregroundStyle(.white).padding(.horizontal, 14)
            .padding(.vertical, 8).background(Color.black.opacity(0.84), in: Capsule()).shadow(
                color: .black.opacity(0.18), radius: 10, y: 4)
        Group {
            if let onDismiss {
                Button(action: onDismiss) { content }.buttonStyle(.plain).accessibilityLabel(message)
                    .accessibilityHint("轻点关闭提示")
            } else {
                content.allowsHitTesting(false)
            }
        }.transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
    }
}

enum PlaybackSettingsSurfaceStyle {
    case sheet, landscapeGlass
    var cardBackground: Color { self == .sheet ? Color(.secondarySystemGroupedBackground) : .white.opacity(0.08) }
    var cardBorder: Color { self == .sheet ? .primary.opacity(0.04) : .white.opacity(0.09) }
    var pillBackground: Color { self == .sheet ? Color(.tertiarySystemFill) : .white.opacity(0.10) }
    var activePillBackground: Color { activePillBackground(tint: .accentColor) }
    var tileBackground: Color { self == .sheet ? Color(.tertiarySystemFill) : .white.opacity(0.08) }
    var activeTileBackground: Color { activeTileBackground(tint: .accentColor) }
    var activeTileBorder: Color { activeTileBorder(tint: .accentColor) }
    var dividerColor: Color { self == .sheet ? Color(.separator).opacity(0.55) : .white.opacity(0.10) }
    func activePillBackground(tint: Color) -> Color { tint.opacity(self == .sheet ? 0.16 : 0.24) }
    func activeTileBackground(tint: Color) -> Color { tint.opacity(self == .sheet ? 0.14 : 0.22) }
    func activeTileBorder(tint: Color) -> Color { tint.opacity(self == .sheet ? 0.32 : 0.38) }
}

struct PlaybackSettingsWrappingFlowLayout: Layout {
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                maxRowWidth = max(maxRowWidth, currentX - spacing)
                currentX = 0
                currentY += rowHeight + rowSpacing
                rowHeight = 0
            }
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        maxRowWidth = max(maxRowWidth, max(0, currentX - spacing))
        let totalHeight = subviews.isEmpty ? 0 : currentY + rowHeight
        return CGSize(width: proposal.width ?? maxRowWidth, height: totalHeight)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + rowSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

enum PlaybackSettingsSummaryFormatter {
    static func danmakuSummary(store: VideoDetailDanmakuSettingsRenderStore) -> String {
        guard store.isDanmakuEnabled else { return "已关闭" }
        return "\(store.danmakuSettings.danmakuKit.displayArea.title) 区域"
    }
    static func diagnosticsCompactSummary(
        diagnostics: PlayerEngineDiagnostics, isListenMode: Bool, forceHardwareDecode: Bool
    ) -> String {
        var parts = [String]()
        if let codec = diagnostics.codec, !codec.isEmpty { parts.append(codec.uppercased()) }
        if !isListenMode, let frameRate = diagnostics.frameRate, !frameRate.isEmpty { parts.append(frameRate) }
        parts.append(forceHardwareDecode ? "硬解优先" : diagnostics.decodePath.title)
        return parts.joined(separator: " · ")
    }
    static func sleepTimerTileTitle(option: VideoListenSleepTimerOption, deadline: Date?, now: Date) -> String {
        if let deadline { return VideoListenSleepTimerCountdownFormatter.text(deadline: deadline, now: now) }
        switch option {
        case .off: return "定时关闭"
        case .endOfCurrent: return "播完本集"
        default: return option.title
        }
    }
    @MainActor static func automaticAudioSubtitle(for detailViewModel: VideoDetailViewModel) -> String {
        guard let variant = detailViewModel.automaticVideoListenAudioVariant else { return "优先选择兼容性较好的音轨" }
        return ["当前 \(variant.title)", variant.subtitle].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

private struct PlaybackSettingsTileButton: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let title: String
    let systemImage: String
    let style: PlaybackSettingsSurfaceStyle
    let isActive: Bool
    var isLoading = false
    var isDisabled = false
    var dimsWhenDisabled = true
    let action: () -> Void
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Button(action: action) {
            VStack(spacing: 5) {
                if isLoading {
                    ProgressView().controlSize(.small).frame(height: 18)
                } else {
                    Image(systemName: systemImage).font(.system(size: 18, weight: .medium)).frame(height: 18)
                        .accessibilityHidden(true)
                }
                Text(title).font(.caption2.weight(.medium)).monospacedDigit().multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
            }.foregroundStyle(isActive ? appTintColor : Color.primary).padding(.horizontal, 6).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: PlaybackSettingsLayoutPolicy.quickTileMinHeight, maxHeight: .infinity)
                .background(isActive ? style.activeTileBackground(tint: appTintColor) : style.tileBackground, in: shape)
                .overlay {
                    shape.strokeBorder(
                        isActive ? style.activeTileBorder(tint: appTintColor) : style.cardBorder, lineWidth: 0.7)
                }.contentShape(shape)
        }.buttonStyle(.borderless).disabled(isDisabled).opacity(isDisabled && dimsWhenDisabled ? 0.45 : 1)
            .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

private struct PlaybackSettingsRowLabel: View {
    let title: String
    var subtitle: String? = nil
    let systemImage: String
    var body: some View {
        Label {
            if let subtitle, !subtitle.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(title).foregroundStyle(.primary)
            }
        } icon: {
            Image(systemName: systemImage).foregroundStyle(.secondary)
        }
    }
}

struct PlaybackSettingsQuickActionsGrid: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var detailViewModel: VideoDetailViewModel
    let viewModel: PlayerStateViewModel
    let libraryStore: LibraryStore
    let style: PlaybackSettingsSurfaceStyle
    let danmakuEnabled: Bool
    let onToggleDanmaku: () -> Void
    let onOpenSleepTimer: () -> Void
    let onOpenQueue: () -> Void
    let onOpenAudio: () -> Void
    let onShowToast: (String) -> Void
    private var columns: [GridItem] {
        let count = PlaybackSettingsLayoutPolicy.quickActionsColumnCount(
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
        return Array(repeating: GridItem(.flexible(), spacing: 8), count: count)
    }
    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            if detailViewModel.isVideoListenModeEnabled {
                quickTile(
                    title: detailViewModel.isSwitchingVideoListenMode ? "切换中" : "听视频中", systemImage: "headphones",
                    isActive: true, isLoading: detailViewModel.isSwitchingVideoListenMode,
                    isDisabled: detailViewModel.isSwitchingVideoListenMode
                ) { detailViewModel.setVideoListenModeEnabled(false) }
                quickTile(title: "播放列表", systemImage: "list.bullet", isActive: false, action: onOpenQueue)
                sleepTimerTile
                quickTile(
                    title: "音质", systemImage: "waveform", isActive: !detailViewModel.videoListenAudioVariants.isEmpty,
                    isDisabled: detailViewModel.videoListenAudioVariants.isEmpty, action: onOpenAudio)
            } else {
                let canUseListen = detailViewModel.isVideoListenModeEnabled || detailViewModel.canUseVideoListenMode
                quickTile(
                    title: detailViewModel.isSwitchingVideoListenMode ? "切换中" : "听视频", systemImage: "headphones",
                    isActive: false, isLoading: detailViewModel.isSwitchingVideoListenMode,
                    isDisabled: !canUseListen || detailViewModel.isSwitchingVideoListenMode
                ) { detailViewModel.setVideoListenModeEnabled(true) }
                quickTile(
                    title: danmakuEnabled ? "弹幕已开" : "弹幕已关",
                    systemImage: danmakuEnabled ? "text.bubble.fill" : "text.bubble", isActive: danmakuEnabled,
                    action: onToggleDanmaku
                ).sensoryFeedback(.selection, trigger: danmakuEnabled)
                    .accessibilityIdentifier("ui.player.danmakuToggle")
                PlaybackSettingsWatchLaterTile(
                    detailViewModel: detailViewModel, libraryStore: libraryStore, style: style, onShowToast: onShowToast
                )
                sleepTimerTile
            }
        }
    }
    @ViewBuilder private var sleepTimerTile: some View {
        if let deadline = detailViewModel.videoListenSleepTimerDeadline {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                quickTile(
                    title: PlaybackSettingsSummaryFormatter.sleepTimerTileTitle(
                        option: detailViewModel.videoListenSleepTimerOption, deadline: deadline, now: context.date),
                    systemImage: "timer", isActive: true, action: onOpenSleepTimer)
            }
        } else {
            quickTile(
                title: PlaybackSettingsSummaryFormatter.sleepTimerTileTitle(
                    option: detailViewModel.videoListenSleepTimerOption, deadline: nil, now: .now),
                systemImage: "timer", isActive: detailViewModel.videoListenSleepTimerOption != .off,
                action: onOpenSleepTimer)
        }
    }
    private func quickTile(
        title: String, systemImage: String, isActive: Bool, isLoading: Bool = false, isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        PlaybackSettingsTileButton(
            title: title, systemImage: systemImage, style: style, isActive: isActive, isLoading: isLoading,
            isDisabled: isDisabled, action: action)
    }
}

private struct PlaybackSettingsWatchLaterTile: View {
    @ObservedObject var detailViewModel: VideoDetailViewModel
    let libraryStore: LibraryStore
    @ObservedObject private var sessionStore: SessionStore
    let style: PlaybackSettingsSurfaceStyle
    let onShowToast: (String) -> Void
    @State private var isAdded: Bool?
    @State private var isBusy = false
    @State private var isLoading = false
    @State private var context: LibraryManagementContext?
    @State private var loadedIdentity: String?
    init(
        detailViewModel: VideoDetailViewModel, libraryStore: LibraryStore, style: PlaybackSettingsSurfaceStyle,
        onShowToast: @escaping (String) -> Void
    ) {
        self.detailViewModel = detailViewModel
        self.libraryStore = libraryStore
        self._sessionStore = ObservedObject(wrappedValue: detailViewModel.sessionStore)
        self.style = style
        self.onShowToast = onShowToast
    }
    private var aid: Int? { detailViewModel.detail.aid }
    private var bvid: String { detailViewModel.detail.bvid }
    private var identity: String {
        "\(aid ?? 0)-\(sessionStore.accountConfigurationVersion)-\(sessionStore.historyAccountCredentialVersion)-\(sessionStore.playbackCredentialVersion)"
    }
    private var effectiveAdded: Bool? {
        if let isAdded { return isAdded }
        guard sessionStore.isLoggedIn else { return nil }
        let snapshot = detailViewModel.api.requestSnapshot(purpose: .historyRead)
        return libraryStore.cachedWatchLaterContains(
            aid: aid, bvid: bvid, accountMID: snapshot.currentUserMID,
            credentialVersion: snapshot.playbackCredentialVersion, cookieHeader: snapshot.cookieHeader)
    }
    private var title: String { isBusy ? "更新中" : (effectiveAdded == true ? "已加稍后再看" : "稍后再看") }
    private var systemImage: String { effectiveAdded == true ? "clock.badge.checkmark" : "clock" }
    private var isActive: Bool { effectiveAdded == true }
    var body: some View {
        PlaybackSettingsTileButton(
            title: title, systemImage: systemImage, style: style, isActive: isActive,
            isLoading: isBusy || (isLoading && effectiveAdded == nil), isDisabled: isBusy || aid == nil,
            dimsWhenDisabled: aid == nil, action: performWatchLaterAction
        ).accessibilityAddTraits(isActive ? .isSelected : []).accessibilityValue(isActive ? "已加入" : "未加入")
            .accessibilityIdentifier("ui.player.watchLater").task(
                id: "\(identity)-\(libraryStore.accountWatchLaterChangeRevision)"
            ) {
                while isBusy || isLoading { do { try await Task.sleep(for: .milliseconds(100)) } catch { return } }
                guard !Task.isCancelled else { return }
                let preservesVisibleState = loadedIdentity == identity && isAdded != nil
                await load(preservingVisibleState: preservesVisibleState, reportError: false)
            }
    }
    private func performWatchLaterAction() {
        guard sessionStore.isLoggedIn else {
            onShowToast("登录后可使用稍后再看")
            return
        }
        guard let aid, !isBusy else { return }
        if loadedIdentity == identity, let context, let currentAdded = isAdded {
            let operationIdentity = identity
            isBusy = true
            Task {
                defer { isBusy = false }
                await toggleWatchLater(
                    aid: aid, currentAdded: currentAdded, context: context, operationIdentity: operationIdentity)
            }
            return
        }
        let wasVisiblySelected = effectiveAdded == true
        let operationIdentity = identity
        isBusy = true
        Task {
            defer { isBusy = false }
            while isLoading { do { try await Task.sleep(for: .milliseconds(60)) } catch { return } }
            if loadedIdentity != operationIdentity || context == nil || isAdded == nil {
                await load(preservingVisibleState: effectiveAdded != nil, reportError: true)
            }
            guard operationIdentity == identity, loadedIdentity == operationIdentity, let resolvedContext = context,
                let resolvedAdded = isAdded
            else { return }
            if resolvedAdded && !wasVisiblySelected {
                Haptics.light()
                onShowToast("已在稍后再看中")
                return
            }
            await toggleWatchLater(
                aid: aid, currentAdded: resolvedAdded, context: resolvedContext, operationIdentity: operationIdentity)
        }
    }
    private func toggleWatchLater(
        aid: Int, currentAdded: Bool, context: LibraryManagementContext, operationIdentity: String
    ) async {
        do {
            let nextAdded = !currentAdded
            try await detailViewModel.api.setWatchLater(aid: aid, added: nextAdded, context: context)
            guard operationIdentity == identity, await detailViewModel.api.isCurrentLibraryContext(context) else {
                return
            }
            self.isAdded = nextAdded
            self.context = context
            self.loadedIdentity = operationIdentity
            Haptics.success()
            onShowToast(nextAdded ? "已添加到稍后再看" : "已从稍后再看移除")
        } catch {
            guard operationIdentity == identity else { return }
            onShowToast(error.localizedDescription)
        }
    }
    private func load(preservingVisibleState: Bool, reportError: Bool) async {
        let readIdentity = identity
        if !preservingVisibleState || loadedIdentity != readIdentity {
            context = nil
            loadedIdentity = nil
            if !preservingVisibleState { isAdded = effectiveAdded }
        }
        guard sessionStore.isLoggedIn, let aid, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let context = try await detailViewModel.api.libraryManagementContext(purpose: .historyRead)
            let entries = try await detailViewModel.api.fetchAccountWatchLater()
            guard !Task.isCancelled, readIdentity == identity,
                await detailViewModel.api.isCurrentLibraryContext(context)
            else { return }
            self.context = context
            self.isAdded = entries.contains { Self.matchesWatchLaterEntry($0, aid: aid, bvid: bvid) }
            self.loadedIdentity = readIdentity
        } catch { if reportError, readIdentity == identity { onShowToast(error.localizedDescription) } }
    }
    private static func matchesWatchLaterEntry(_ entry: AccountVideoEntry, aid: Int, bvid: String) -> Bool {
        if let entryAID = entry.aid, entryAID == aid { return true }
        let normalizedTarget = bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedEntry = entry.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        return !normalizedTarget.isEmpty && !normalizedEntry.isEmpty
            && normalizedEntry.caseInsensitiveCompare(normalizedTarget) == .orderedSame
    }
}

struct PlaybackSettingsMultitaskAndCaptureRows: View {
    let viewModel: PlayerStateViewModel
    let libraryStore: LibraryStore
    let usesLandscapePanel: Bool
    let onShowToast: (String) -> Void
    @State private var isCapturingScreenshot = false

    private var pipBinding: Binding<Bool> {
        Binding(
            get: { libraryStore.pictureInPictureEnabled },
            set: { libraryStore.setPictureInPictureEnabled($0) })
    }
    private var exitMiniWindowBinding: Binding<Bool> {
        Binding(
            get: { libraryStore.autoPictureInPictureOnExitEnabled },
            set: { libraryStore.setAutoPictureInPictureOnExitEnabled($0) })
    }
    private var backgroundPlaybackBinding: Binding<Bool> {
        Binding(
            get: { libraryStore.backgroundPlaybackEnabled },
            set: { next in
                libraryStore.setBackgroundPlaybackEnabled(next)
                viewModel.setBackgroundPlaybackEnabled(next)
            })
    }

    var body: some View {
        if usesLandscapePanel {
            VStack(spacing: 0) {
                SurfaceOnlyLandscapeToggleRow(
                    title: "系统画中画",
                    systemImage: libraryStore.pictureInPictureEnabled ? "pip.fill" : "pip",
                    accessory: nil,
                    isOn: pipBinding
                ).accessibilityIdentifier("ui.player.pictureInPicture")
                Divider().padding(.leading, 44)
                SurfaceOnlyLandscapeToggleRow(
                    title: "返回变小窗",
                    systemImage: libraryStore.autoPictureInPictureOnExitEnabled
                        ? "rectangle.inset.bottomright.filled" : "rectangle.on.rectangle",
                    accessory: nil,
                    isOn: exitMiniWindowBinding
                ).accessibilityIdentifier("ui.player.autoPictureInPictureOnExit")
                Divider().padding(.leading, 44)
                SurfaceOnlyLandscapeToggleRow(
                    title: "后台播放",
                    systemImage: libraryStore.backgroundPlaybackEnabled ? "speaker.wave.2.fill" : "speaker.wave.2",
                    accessory: nil,
                    isOn: backgroundPlaybackBinding
                ).accessibilityIdentifier("ui.player.backgroundPlayback")
                Divider().padding(.leading, 44)
                SurfaceOnlyLandscapeMenuRow(
                    title: isCapturingScreenshot ? "正在保存截图…" : "画面截图",
                    systemImage: "camera",
                    accessory: nil,
                    showsChevron: false,
                    action: captureScreenshot
                )
                .disabled(isCapturingScreenshot)
                .opacity(isCapturingScreenshot ? 0.5 : 1)
                .accessibilityIdentifier("ui.player.screenshot")
            }.surfaceOnlyLandscapeGlassGroup()
        } else {
            Toggle(isOn: pipBinding) {
                PlaybackSettingsRowLabel(
                    title: "系统画中画",
                    subtitle: "切到桌面或其他应用时悬浮播放",
                    systemImage: libraryStore.pictureInPictureEnabled ? "pip.fill" : "pip")
            }.accessibilityIdentifier("ui.player.pictureInPicture")
            Toggle(isOn: exitMiniWindowBinding) {
                PlaybackSettingsRowLabel(
                    title: "返回变小窗",
                    subtitle: "退出播放页时自动缩小到应用内小窗",
                    systemImage: libraryStore.autoPictureInPictureOnExitEnabled
                        ? "rectangle.inset.bottomright.filled" : "rectangle.on.rectangle")
            }.accessibilityIdentifier("ui.player.autoPictureInPictureOnExit")
            Toggle(isOn: backgroundPlaybackBinding) {
                PlaybackSettingsRowLabel(
                    title: "后台播放",
                    subtitle: "锁屏或退回后台后继续播放音频",
                    systemImage: libraryStore.backgroundPlaybackEnabled ? "speaker.wave.2.fill" : "speaker.wave.2")
            }.accessibilityIdentifier("ui.player.backgroundPlayback")
            Button(action: captureScreenshot) {
                HStack {
                    PlaybackSettingsRowLabel(
                        title: isCapturingScreenshot ? "正在保存截图…" : "画面截图",
                        systemImage: "camera")
                    Spacer()
                    if isCapturingScreenshot {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .tint(.primary)
            .disabled(isCapturingScreenshot)
            .accessibilityIdentifier("ui.player.screenshot")
        }
    }

    private func captureScreenshot() {
        guard !isCapturingScreenshot else { return }
        isCapturingScreenshot = true
        Task { @MainActor in
            defer { isCapturingScreenshot = false }
            let result = await PlaybackScreenshotSaver.captureAndSave(from: viewModel)
            if result == .saved { Haptics.success() }
            onShowToast(result.toastMessage)
        }
    }
}

struct PlaybackSettingsInlineSelectorsCard: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var detailViewModel: VideoDetailViewModel
    @ObservedObject var viewModel: PlayerStateViewModel
    let libraryStore: LibraryStore
    let style: PlaybackSettingsSurfaceStyle
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            speedSection
            Rectangle().fill(style.dividerColor).frame(height: 0.5)
            if detailViewModel.isVideoListenModeEnabled {
                orderSection(
                    options: VideoListenPlaybackOrder.allCases, selected: libraryStore.videoListenPlaybackOrder,
                    title: \.title, select: libraryStore.setVideoListenPlaybackOrder)
            } else {
                orderSection(
                    options: VideoPlaybackOrder.allCases, selected: libraryStore.videoPlaybackOrder, title: \.title,
                    select: libraryStore.setVideoPlaybackOrder)
                Rectangle().fill(style.dividerColor).frame(height: 0.5)
                PlayerVideoDisplaySelectorsSection(viewModel: viewModel, style: style)
            }
        }
    }
    private var speedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("播放倍速").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Text(viewModel.playbackRate.title).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(
                    appTintColor)
            }
            Group {
                if PlaybackSettingsLayoutPolicy.usesWrappingSpeedLayout(
                    isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
                {
                    PlaybackSettingsWrappingFlowLayout(spacing: 7, rowSpacing: 7) {
                        ForEach(BiliPlaybackRate.allCases) { rate in
                            speedPillButton(rate: rate, expandsHorizontally: false)
                        }
                    }
                } else {
                    HStack(spacing: 6) {
                        ForEach(BiliPlaybackRate.allCases) { rate in
                            speedPillButton(rate: rate, expandsHorizontally: true)
                        }
                    }
                }
            }.sensoryFeedback(.selection, trigger: viewModel.playbackRate)
        }
    }
    private func speedPillButton(rate: BiliPlaybackRate, expandsHorizontally: Bool) -> some View {
        let isSelected = viewModel.playbackRate == rate
        return Button {
            viewModel.setPlaybackRate(rate)
        } label: {
            Text(rate.title).font(.footnote.weight(isSelected ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(isSelected ? appTintColor : Color.primary)
                .padding(.horizontal, expandsHorizontally ? 4 : 12).padding(.vertical, 6)
                .frame(
                    maxWidth: expandsHorizontally ? .infinity : nil,
                    minHeight: PlaybackSettingsLayoutPolicy.selectorPillMinHeight
                )
                .background(
                    isSelected ? style.activeTileBackground(tint: appTintColor) : style.pillBackground, in: Capsule()
                ).overlay {
                    Capsule().strokeBorder(
                        isSelected ? style.activeTileBorder(tint: appTintColor) : .clear, lineWidth: 0.7)
                }.contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityLabel(rate.title).accessibilityAddTraits(isSelected ? .isSelected : [])
    }
    private func orderSection<Option: Identifiable & Equatable>(
        options: [Option], selected: Option, title: KeyPath<Option, String>, select: @escaping (Option) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("播放顺序").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Text(selected[keyPath: title]).font(.caption).foregroundStyle(.secondary)
            }
            PlaybackSettingsWrappingFlowLayout(spacing: 7, rowSpacing: 7) {
                ForEach(options) { option in
                    let isSelected = selected == option
                    let label = option[keyPath: title]
                    Button {
                        select(option)
                    } label: {
                        Text(label).font(.caption.weight(isSelected ? .semibold : .regular)).foregroundStyle(
                            isSelected ? appTintColor : Color.primary
                        ).padding(.horizontal, 12).padding(.vertical, 6)
                            .frame(minHeight: PlaybackSettingsLayoutPolicy.selectorPillMinHeight).background(
                                isSelected ? style.activeTileBackground(tint: appTintColor) : style.pillBackground,
                                in: Capsule()
                            ).overlay {
                                Capsule().strokeBorder(
                                    isSelected ? style.activeTileBorder(tint: appTintColor) : .clear, lineWidth: 0.7)
                            }.contentShape(Capsule())
                    }.buttonStyle(.plain).accessibilityLabel(label).accessibilityAddTraits(
                        isSelected ? .isSelected : [])
                }
            }.sensoryFeedback(.selection, trigger: selected).accessibilityIdentifier("ui.player.playbackOrder")
        }
    }
}

enum SurfaceOnlyPlaybackFormatText {
    static func decodeTitle(for diagnostics: PlayerEngineDiagnostics) -> String {
        var parts = [diagnostics.decodePath.title]
        if diagnostics.hardwareDecodeRequested { parts.append("硬解") }
        if let isHardwareDecodeCompatible = diagnostics.isHardwareDecodeCompatible {
            parts.append(isHardwareDecodeCompatible ? "硬解兼容" : "硬解不兼容")
        }
        return parts.joined(separator: " · ")
    }
    static func videoFormatTitle(for diagnostics: PlayerEngineDiagnostics) -> String {
        var parts = [String]()
        if let codec = diagnostics.codec, !codec.isEmpty { parts.append(codecDisplayName(codec)) }
        if let resolution = diagnostics.resolution, !resolution.isEmpty { parts.append(resolution) }
        if let frameRate = diagnostics.frameRate, !frameRate.isEmpty { parts.append(frameRate) }
        if let dynamicRangeTitle = dynamicRangeTitle(for: diagnostics.dynamicRange) { parts.append(dynamicRangeTitle) }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        let description = diagnostics.compactDescription
        return description.isEmpty ? "未知" : description
    }
    static func dynamicRangeDisplayTitle(for dynamicRange: BiliVideoDynamicRange) -> String {
        dynamicRangeTitle(for: dynamicRange) ?? "SDR"
    }
    private static func dynamicRangeTitle(for dynamicRange: BiliVideoDynamicRange) -> String? {
        switch dynamicRange {
        case .sdr: nil
        case .hdr10: "HDR"
        case .hlg: "HLG"
        case .dolbyVision: "杜比视界"
        }
    }
    private static func codecDisplayName(_ codec: String) -> String {
        switch codec.uppercased() {
        case "AVC": "H.264 / AVC"
        case "HEVC": "HEVC / H.265"
        default: codec
        }
    }
}

nonisolated enum PlaybackDeveloperMenuPolicy {
    static let showsPlayerDebugEntriesKey = "cc.bili.playback.showsPlayerDebugEntries.v1"
    static func showsDebugControls(showsPlayerDebugEntries: Bool, showsRecoveryTestEntry: Bool) -> Bool {
        showsPlayerDebugEntries || showsRecoveryTestEntry
    }
}

private struct SurfaceOnlyDiagnosticsCompactSummaryText: View {
    @ObservedObject var diagnosticsStore: PlayerDiagnosticsStore
    let isListenMode: Bool
    let forceHardwareDecode: Bool
    var body: some View {
        Text(
            PlaybackSettingsSummaryFormatter.diagnosticsCompactSummary(
                diagnostics: diagnosticsStore.engineDiagnostics,
                isListenMode: isListenMode,
                forceHardwareDecode: forceHardwareDecode)
        )
    }
}

private struct SurfaceOnlyLandscapeDiagnosticsMenuRow: View {
    @ObservedObject var diagnosticsStore: PlayerDiagnosticsStore
    let isListenMode: Bool
    let forceHardwareDecode: Bool
    let action: () -> Void
    var body: some View {
        SurfaceOnlyLandscapeMenuRow(
            title: "解码与播放信息", systemImage: "cpu",
            accessory: PlaybackSettingsSummaryFormatter.diagnosticsCompactSummary(
                diagnostics: diagnosticsStore.engineDiagnostics,
                isListenMode: isListenMode,
                forceHardwareDecode: forceHardwareDecode), showsChevron: true, action: action)
    }
}

struct SurfaceOnlyPlaybackDiagnosticsAndInfoPage: View {
    @AppStorage(PlaybackDeveloperMenuPolicy.showsPlayerDebugEntriesKey) private var showsPlayerDebugEntries = false
    @AppStorage(PlaybackRecoveryTestSettings.showsPlayerMenuEntryKey) private var showsRecoveryTestEntry = false
    @ObservedObject var detailViewModel: VideoDetailViewModel
    @ObservedObject var viewModel: PlayerStateViewModel
    @ObservedObject private var diagnosticsStore: PlayerDiagnosticsStore
    let libraryStore: LibraryStore
    let usesLandscapePanel: Bool
    init(
        detailViewModel: VideoDetailViewModel, viewModel: PlayerStateViewModel,
        libraryStore: LibraryStore, usesLandscapePanel: Bool
    ) {
        self.detailViewModel = detailViewModel
        self.viewModel = viewModel
        self._diagnosticsStore = ObservedObject(wrappedValue: viewModel.diagnosticsStore)
        self.libraryStore = libraryStore
        self.usesLandscapePanel = usesLandscapePanel
    }
    private var showsDebugControls: Bool {
        PlaybackDeveloperMenuPolicy.showsDebugControls(
            showsPlayerDebugEntries: showsPlayerDebugEntries, showsRecoveryTestEntry: showsRecoveryTestEntry)
    }
    var body: some View {
        if usesLandscapePanel {
            ScrollView {
                VStack(spacing: 12) {
                    VStack(spacing: 0) {
                        SurfaceOnlyLandscapeInfoRow(
                            title: mediaFormatLabel, systemImage: mediaFormatSystemImage, value: videoFormatTitle)
                        Divider().padding(.leading, 44)
                        SurfaceOnlyLandscapeInfoRow(title: "解码路径", systemImage: "cpu", value: decodeTitle)
                        Divider().padding(.leading, 44)
                        SurfaceOnlyLandscapeInfoRow(title: "动态范围", systemImage: "sparkles.tv", value: dynamicRangeTitle)
                    }.surfaceOnlyLandscapeGlassGroup()
                    if showsDebugControls {
                        VStack(spacing: 0) {
                            SurfaceOnlyLandscapeToggleRow(
                                title: "硬解优先", systemImage: "cpu", accessory: nil, isOn: forceHardwareDecodeBinding)
                            Divider().padding(.leading, 44)
                            SurfaceOnlyLandscapeToggleRow(
                                title: "播放性能诊断", systemImage: "waveform.path.ecg.rectangle", accessory: nil,
                                isOn: performanceOverlayBinding)
                            Divider().padding(.leading, 44)
                            SurfaceOnlyLandscapeToggleRow(
                                title: "播放控件边缘遮罩", systemImage: "rectangle.topthird.inset.filled", accessory: nil,
                                isOn: edgeScrimBinding)
                        }.surfaceOnlyLandscapeGlassGroup()
                    }
                }.padding(12)
            }
        } else {
            Form {
                Section("当前流媒体信息") {
                    LabeledContent(mediaFormatLabel, value: videoFormatTitle)
                    LabeledContent("解码路径", value: decodeTitle)
                    LabeledContent("动态范围", value: dynamicRangeTitle)
                }
                if showsDebugControls {
                    Section("解码与调试选项") {
                        Toggle(isOn: forceHardwareDecodeBinding) {
                            PlaybackSettingsRowLabel(title: "硬解优先", systemImage: "cpu")
                        }
                        Toggle(isOn: performanceOverlayBinding) {
                            PlaybackSettingsRowLabel(title: "播放性能诊断", systemImage: "waveform.path.ecg.rectangle")
                        }
                        Toggle(isOn: edgeScrimBinding) {
                            PlaybackSettingsRowLabel(title: "播放控件边缘遮罩", systemImage: "rectangle.topthird.inset.filled")
                        }
                    }
                }
            }.formStyle(.grouped).navigationTitle("解码与播放信息").navigationBarTitleDisplayMode(.inline)
        }
    }
    private func storeToggle(_ keyPath: KeyPath<LibraryStore, Bool>, _ set: @escaping @MainActor (Bool) -> Void)
        -> Binding<Bool> {
        Binding(get: { libraryStore[keyPath: keyPath] }, set: set)
    }
    private var forceHardwareDecodeBinding: Binding<Bool> {
        storeToggle(\.forceHardwareDecodeEnabled, libraryStore.setForceHardwareDecodeEnabled)
    }
    private var performanceOverlayBinding: Binding<Bool> {
        storeToggle(\.playerPerformanceOverlayEnabled, libraryStore.setPlayerPerformanceOverlayEnabled)
    }
    private var edgeScrimBinding: Binding<Bool> {
        storeToggle(\.playerControlEdgeScrimEnabled, libraryStore.setPlayerControlEdgeScrimEnabled)
    }
    private var decodeTitle: String { SurfaceOnlyPlaybackFormatText.decodeTitle(for: diagnosticsStore.engineDiagnostics) }
    private var videoFormatTitle: String {
        SurfaceOnlyPlaybackFormatText.videoFormatTitle(for: diagnosticsStore.engineDiagnostics)
    }
    private var dynamicRangeTitle: String {
        SurfaceOnlyPlaybackFormatText.dynamicRangeDisplayTitle(for: diagnosticsStore.engineDiagnostics.dynamicRange)
    }
    private var mediaFormatLabel: String { detailViewModel.isVideoListenModeEnabled ? "音频格式" : "视频格式" }
    private var mediaFormatSystemImage: String { detailViewModel.isVideoListenModeEnabled ? "waveform" : "film" }
}

private struct PlaybackSettingsToastOverlayModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var message: String?
    let topPadding: CGFloat
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let text = message {
                PlaybackSettingsToastBanner(message: text) {
                    dismissToast()
                }.padding(.top, topPadding)
            }
        }.task(id: message) {
            guard let text = message else { return }
            AccessibilityNotification.Announcement(text).post()
            let duration = PlaybackSettingsLayoutPolicy.toastDurationSeconds(
                isVoiceOverRunning: UIAccessibility.isVoiceOverRunning,
                isSwitchControlRunning: UIAccessibility.isSwitchControlRunning)
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            dismissToast()
        }
    }
    private func dismissToast() {
        if reduceMotion {
            message = nil
        } else {
            withAnimation(.easeInOut(duration: 0.2)) { message = nil }
        }
    }
}

extension View {
    @ViewBuilder func surfaceOnlyLandscapeGlassGroup() -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        self.background(Color.white.opacity(0.08), in: shape).overlay {
            shape.strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5)
        }
    }
    fileprivate func playbackSettingsToastOverlay(message: Binding<String?>, topPadding: CGFloat) -> some View {
        self.modifier(PlaybackSettingsToastOverlayModifier(message: message, topPadding: topPadding))
    }
}

struct SurfaceOnlyLandscapeToggleRow: View {
    let title, systemImage: String
    let accessory: String?
    @Binding var isOn: Bool
    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                Image(systemName: systemImage).font(.system(size: 16, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(width: 22)
                Text(title).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                Spacer(minLength: 8)
                if let accessory { Text(accessory).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            }.frame(minHeight: 44).padding(.leading, 12)
        }.toggleStyle(.switch).padding(.trailing, 12).contentShape(Rectangle())
    }
}

struct SurfaceOnlyLandscapeMenuRow: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let title: String
    let subtitle: String?
    let systemImage: String?
    let accessory: String?
    let showsChevron: Bool
    let isSelected: Bool
    let action: () -> Void
    init(
        title: String, subtitle: String? = nil, systemImage: String?, accessory: String?, showsChevron: Bool,
        isSelected: Bool = false, action: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.accessory = accessory
        self.showsChevron = showsChevron
        self.isSelected = isSelected
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 16, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(width: 22)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let accessory { Text(accessory).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                if isSelected {
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(appTintColor).accessibilityHidden(true)
                }
                if showsChevron {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }.frame(minHeight: 44).padding(.horizontal, 12).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct SurfaceOnlyLandscapeInfoRow: View {
    let title, systemImage: String
    let value: String?
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage).font(.system(size: 16, weight: .semibold)).foregroundStyle(.secondary).frame(
                width: 22)
            Text(title).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 8)
            if let value {
                Text(value).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.trailing).lineLimit(
                    2)
            }
        }.frame(minHeight: 44).padding(.horizontal, 12)
    }
}

private struct PlaybackSettingsChoiceItem: Identifiable {
    let id: String
    let title: String
    var subtitle: String? = nil
    let systemImage: String?
    var isSelected = false
    var isDisabled = false
    let action: () -> Void
}

private struct PlaybackSettingsAdaptiveMenuPage: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let navigationTitle: String
    var switchingMessage: String? = nil
    let items: [PlaybackSettingsChoiceItem]
    let usesLandscapePanel: Bool
    var body: some View {
        if usesLandscapePanel {
            ScrollView {
                VStack(spacing: 10) {
                    if let switchingMessage {
                        PlayerInlineLoadingIndicator(message: switchingMessage).accessibilityLabel(switchingMessage)
                            .padding(.vertical, 7).frame(maxWidth: .infinity).surfaceOnlyLandscapeGlassGroup()
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            SurfaceOnlyLandscapeMenuRow(
                                title: item.title, subtitle: item.subtitle, systemImage: item.systemImage,
                                accessory: nil, showsChevron: false, isSelected: item.isSelected, action: item.action
                            ).disabled(item.isDisabled).opacity(item.isDisabled ? 0.45 : 1)
                            if index < items.count - 1 { Divider().padding(.leading, 44) }
                        }
                    }.surfaceOnlyLandscapeGlassGroup()
                }.padding(12)
            }
        } else {
            List {
                if let switchingMessage {
                    PlayerInlineLoadingIndicator(message: switchingMessage).accessibilityLabel(switchingMessage).frame(
                        maxWidth: .infinity
                    ).padding(.vertical, 6).listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                }
                ForEach(items) { item in
                    Button(action: item.action) {
                        HStack(spacing: 12) {
                            if let systemImage = item.systemImage {
                                Image(systemName: systemImage).foregroundStyle(.secondary).frame(width: 22)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).foregroundStyle(.primary)
                                if let subtitle = item.subtitle, !subtitle.isEmpty {
                                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 8)
                            if item.isSelected {
                                Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(appTintColor).accessibilityHidden(true)
                            }
                        }.contentShape(Rectangle())
                    }.disabled(item.isDisabled).opacity(item.isDisabled ? 0.45 : 1)
                        .accessibilityAddTraits(item.isSelected ? .isSelected : [])
                }
            }.listStyle(.insetGrouped).navigationTitle(navigationTitle).navigationBarTitleDisplayMode(.inline)
                .softTopScrollEdgeContainer()
        }
    }
}

private struct SurfaceOnlyQualityChoicesPage: View {
    @ObservedObject var qualityStore: VideoDetailQualityControlRenderStore
    let usesLandscapePanel: Bool
    let closeSheet: () -> Void
    let selectPlayVariant: (PlayVariant) -> Void
    var body: some View {
        PlaybackSettingsAdaptiveMenuPage(
            navigationTitle: "清晰度", switchingMessage: qualityStore.isSwitchingPlayQuality ? "正在切换清晰度" : nil,
            items: qualityStore.qualityMenuItems.map { item in
                let isSelected = VideoDetailQualityMenuPresentationPolicy.isSelected(item)
                let leadingIcon = VideoDetailQualityMenuPresentationPolicy.statusSystemImage(for: item)
                return PlaybackSettingsChoiceItem(
                    id: item.id, title: item.title, subtitle: item.subtitle, systemImage: leadingIcon,
                    isSelected: isSelected, isDisabled: item.isDisabled
                ) {
                    selectPlayVariant(item.variant)
                    closeSheet()
                }
            }, usesLandscapePanel: usesLandscapePanel)
    }
}

private struct SurfaceOnlyAudioChoicesPage: View {
    @ObservedObject var detailViewModel: VideoDetailViewModel
    let usesLandscapePanel: Bool
    let closeSheet: () -> Void
    var body: some View {
        let autoItem = PlaybackSettingsChoiceItem(
            id: "auto", title: "自动",
            subtitle: PlaybackSettingsSummaryFormatter.automaticAudioSubtitle(for: detailViewModel),
            systemImage: "wand.and.stars",
            isSelected: detailViewModel.selectedVideoListenAudioPreferenceKey == nil
        ) {
            detailViewModel.selectVideoListenAudioVariant(nil)
            closeSheet()
        }
        let variantItems = detailViewModel.videoListenAudioVariants.map { variant in
            PlaybackSettingsChoiceItem(
                id: variant.id, title: variant.title, subtitle: variant.subtitle,
                systemImage: variant.systemImage,
                isSelected: detailViewModel.selectedVideoListenAudioPreferenceKey == variant.preferenceKey
            ) {
                detailViewModel.selectVideoListenAudioVariant(variant)
                closeSheet()
            }
        }
        PlaybackSettingsAdaptiveMenuPage(
            navigationTitle: "音质", switchingMessage: detailViewModel.isSwitchingVideoListenMode ? "正在切换音质" : nil,
            items: [autoItem] + variantItems, usesLandscapePanel: usesLandscapePanel)
    }
}

private struct SurfaceOnlyVideoListenSleepTimerPage: View {
    @ObservedObject var detailViewModel: VideoDetailViewModel
    let usesLandscapePanel: Bool
    let closeSheet: () -> Void
    var body: some View {
        PlaybackSettingsAdaptiveMenuPage(
            navigationTitle: "定时关闭",
            items: VideoListenSleepTimerOption.allCases.map { option in
                PlaybackSettingsChoiceItem(
                    id: option.rawValue, title: option.title, systemImage: option.systemImage,
                    isSelected: detailViewModel.videoListenSleepTimerOption == option
                ) {
                    detailViewModel.setVideoListenSleepTimer(option)
                    closeSheet()
                }
            }, usesLandscapePanel: usesLandscapePanel)
    }
}

nonisolated enum VideoListenQueuePresentationPolicy {
    static func sectionHeaderTitle(sourceTitle: String, currentIndex: Int?, totalCount: Int) -> String {
        guard totalCount > 0 else { return "来源：\(sourceTitle)" }
        let oneBased = min(max((currentIndex ?? 0) + 1, 1), totalCount)
        return "来源：\(sourceTitle) · 第 \(oneBased) / \(totalCount) 项"
    }

    static func shouldAutoScrollToCurrent(currentIndex: Int?, initialFoldCount: Int = 3) -> Bool {
        guard let currentIndex else { return false }
        return currentIndex >= initialFoldCount
    }
}

struct SurfaceOnlyVideoListenQueuePage: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var detailViewModel: VideoDetailViewModel
    var usesLandscapePanel = false
    let closeSheet: () -> Void
    private var entries: [VideoListenQueueEntry] { detailViewModel.videoListenQueueEntries }
    private var currentEntryIndex: Int? { entries.firstIndex(where: \.isCurrent) }
    private var queueHeaderText: String {
        VideoListenQueuePresentationPolicy.sectionHeaderTitle(
            sourceTitle: detailViewModel.videoListenQueueSession.source.title,
            currentIndex: currentEntryIndex,
            totalCount: entries.count)
    }
    var body: some View {
        ScrollViewReader { scrollProxy in
            Group {
                if usesLandscapePanel {
                    ScrollView {
                        if entries.isEmpty {
                            emptyStateView(usesSubheadline: true).padding(.vertical, 18)
                                .surfaceOnlyLandscapeGlassGroup()
                                .padding(12)
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(queueHeaderText)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                    .padding(.horizontal, 6)
                                VStack(spacing: 0) {
                                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                                        SurfaceOnlyLandscapeMenuRow(
                                            title: entry.title, subtitle: entry.subtitle,
                                            systemImage: entry.isCurrent ? "speaker.wave.2.fill" : "play.circle",
                                            accessory: entry.isCurrent ? "正在播放" : nil, showsChevron: false,
                                            isSelected: entry.isCurrent
                                        ) {
                                            detailViewModel.selectVideoListenQueueEntry(entry)
                                            closeSheet()
                                        }
                                        .id(entry.id)
                                        .task { await detailViewModel.loadMoreVideoListenQueueIfNeeded(current: entry) }
                                        if index < entries.count - 1 {
                                            Divider().padding(.leading, 44)
                                        }
                                    }
                                    if detailViewModel.isLoadingVideoListenQueue {
                                        Divider().padding(.leading, 44)
                                        loadingMoreRow.frame(maxWidth: .infinity).padding(.vertical, 12)
                                    } else if detailViewModel.videoListenQueueLoadFailed, entries.count <= 1 {
                                        Divider().padding(.leading, 44)
                                        reloadQueueButton.padding(.vertical, 10)
                                    } else if detailViewModel.videoListenQueueSession.isLoadingMore {
                                        ProgressView().controlSize(.small).frame(maxWidth: .infinity)
                                            .padding(.vertical, 12)
                                    }
                                }.surfaceOnlyLandscapeGlassGroup()
                            }.padding(12)
                        }
                    }
                } else if entries.isEmpty {
                    portraitEmptyStateView
                        .navigationTitle("播放列表")
                        .navigationBarTitleDisplayMode(.inline)
                        .softTopScrollEdgeContainer()
                } else {
                    List {
                        Section {
                            ForEach(entries) { entry in
                                Button {
                                    detailViewModel.selectVideoListenQueueEntry(entry)
                                    closeSheet()
                                } label: {
                                    Label {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(entry.title)
                                                    .fontWeight(entry.isCurrent ? .semibold : .regular)
                                                    .foregroundStyle(entry.isCurrent ? appTintColor : .primary)
                                                if let subtitle = entry.subtitle {
                                                    Text(subtitle)
                                                        .font(.caption)
                                                        .monospacedDigit()
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                            Spacer(minLength: 8)
                                            if entry.isCurrent {
                                                Text("正在播放")
                                                    .font(.caption.weight(.medium))
                                                    .foregroundStyle(appTintColor)
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 14, weight: .semibold))
                                                    .foregroundStyle(appTintColor)
                                                    .accessibilityHidden(true)
                                            }
                                        }
                                    } icon: {
                                        Image(systemName: entry.isCurrent ? "speaker.wave.2.fill" : "play.circle")
                                            .foregroundStyle(entry.isCurrent ? appTintColor : .secondary)
                                    }
                                }
                                .id(entry.id)
                                .accessibilityAddTraits(entry.isCurrent ? .isSelected : [])
                                .task { await detailViewModel.loadMoreVideoListenQueueIfNeeded(current: entry) }
                            }
                            if detailViewModel.isLoadingVideoListenQueue {
                                HStack(spacing: 8) {
                                    Spacer()
                                    loadingMoreRow
                                    Spacer()
                                }
                            } else if detailViewModel.videoListenQueueLoadFailed, entries.count <= 1 {
                                reloadQueueButton
                            } else if detailViewModel.videoListenQueueSession.isLoadingMore {
                                HStack {
                                    Spacer()
                                    ProgressView().controlSize(.small)
                                    Spacer()
                                }
                            }
                        } header: {
                            Text(queueHeaderText).monospacedDigit()
                        }
                    }.listStyle(.insetGrouped).navigationTitle("播放列表").navigationBarTitleDisplayMode(.inline)
                        .softTopScrollEdgeContainer()
                }
            }
            .onAppear { scrollToCurrentIfNeeded(using: scrollProxy, animated: false) }
            .onChange(of: entries.count) { oldCount, newCount in
                if oldCount <= 1, newCount > 1 {
                    scrollToCurrentIfNeeded(using: scrollProxy, animated: !reduceMotion)
                }
            }
        }.task { await detailViewModel.prepareVideoListenQueue() }
    }
    private func scrollToCurrentIfNeeded(using proxy: ScrollViewProxy, animated: Bool) {
        guard VideoListenQueuePresentationPolicy.shouldAutoScrollToCurrent(currentIndex: currentEntryIndex),
            let currentID = currentEntryIndex.map({ entries[$0].id })
        else { return }
        DispatchQueue.main.async {
            if animated && !reduceMotion {
                withAnimation(.smooth(duration: 0.2)) { proxy.scrollTo(currentID, anchor: .center) }
            } else {
                proxy.scrollTo(currentID, anchor: .center)
            }
        }
    }
    @ViewBuilder private var portraitEmptyStateView: some View {
        if detailViewModel.isLoadingVideoListenQueue {
            ProgressView("正在载入播放列表")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if detailViewModel.videoListenQueueLoadFailed {
            ContentUnavailableView {
                Label("播放列表载入失败", systemImage: "exclamationmark.triangle")
            } description: {
                if let errorMessage = detailViewModel.videoListenQueueSession.errorMessage, !errorMessage.isEmpty {
                    Text(errorMessage)
                } else {
                    Text("请检查网络连接后重试。")
                }
            } actions: {
                Button("重新载入") {
                    Task { await detailViewModel.prepareVideoListenQueue() }
                }
                .buttonStyle(.borderedProminent)
                .tint(appTintFillColor)
            }
        } else {
            ContentUnavailableView("没有可播放内容", systemImage: "music.note.list")
        }
    }
    private func emptyStateView(usesSubheadline: Bool) -> some View {
        VStack(spacing: 10) {
            if detailViewModel.isLoadingVideoListenQueue {
                ProgressView().controlSize(.small)
                Text("正在载入播放列表").font(usesSubheadline ? .subheadline : nil).foregroundStyle(.secondary)
            } else {
                Text(detailViewModel.videoListenQueueLoadFailed ? "播放列表载入失败" : "没有可播放内容").font(
                    usesSubheadline ? .subheadline : nil
                ).foregroundStyle(.secondary)
                if detailViewModel.videoListenQueueLoadFailed {
                    Button {
                        Task { await detailViewModel.prepareVideoListenQueue() }
                    } label: {
                        Text("重新载入").font(.subheadline.weight(.semibold)).padding(.horizontal, 12).frame(minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(appTintColor)
                }
            }
        }.frame(maxWidth: .infinity)
    }
    private var loadingMoreRow: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("正在载入更多视频").font(.subheadline).foregroundStyle(.secondary)
        }
    }
    private var reloadQueueButton: some View {
        Button {
            Task { await detailViewModel.prepareVideoListenQueue() }
        } label: {
            Label("重新载入播放列表", systemImage: "arrow.clockwise")
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(appTintColor)
    }
}

private struct SurfaceOnlyDanmakuSettingsPage: View {
    @ObservedObject var detailViewModel: VideoDetailViewModel
    @ObservedObject private var danmakuSettingsStore: VideoDetailDanmakuSettingsRenderStore
    let toggleDanmaku: () -> Void
    let usesLandscapePanel: Bool
    init(detailViewModel: VideoDetailViewModel, toggleDanmaku: @escaping () -> Void, usesLandscapePanel: Bool) {
        self.detailViewModel = detailViewModel
        self._danmakuSettingsStore = ObservedObject(wrappedValue: detailViewModel.danmakuSettingsRenderStore)
        self.toggleDanmaku = toggleDanmaku
        self.usesLandscapePanel = usesLandscapePanel
    }
    var body: some View {
        let update: (DanmakuSettings) -> Void = { detailViewModel.updateDanmakuSettings($0) }
        let content = ScrollView {
            DanmakuSettingsUnifiedContent(
                isDanmakuEnabled: danmakuSettingsStore.isDanmakuEnabled, settings: danmakuSettingsStore.danmakuSettings,
                hidesDanmakuInPortrait: danmakuSettingsStore.hidesInPortraitBinding(updateSettings: update),
                style: usesLandscapePanel ? .landscapeGlass : .sheet, toggleDanmaku: toggleDanmaku,
                updateSettings: update
            ).padding(.horizontal, usesLandscapePanel ? 12 : 16).padding(.vertical, 12)
        }
        if usesLandscapePanel {
            content
        } else {
            content.navigationTitle("弹幕设置").navigationBarTitleDisplayMode(.inline)
        }
    }
}

private enum SurfaceOnlySettingsSubpage: Hashable, Identifiable {
    case quality, audio, queue, sleepTimer, danmaku, danmakuStability, diagnosticsAndInfo, recoveryTest
    var id: Self { self }
    var title: String {
        switch self {
        case .quality: "清晰度"
        case .audio: "音质"
        case .queue: "播放列表"
        case .sleepTimer: "定时关闭"
        case .danmaku: "弹幕设置"
        case .danmakuStability: "弹幕稳定性巡检"
        case .diagnosticsAndInfo: "解码与播放信息"
        case .recoveryTest: "自动恢复测试"
        }
    }
}

@MainActor @ViewBuilder private func surfaceOnlySettingsSubpageView(
    _ target: SurfaceOnlySettingsSubpage, usesLandscapePanel: Bool, detailViewModel: VideoDetailViewModel,
    viewModel: PlayerStateViewModel, libraryStore: LibraryStore, qualityStore: VideoDetailQualityControlRenderStore,
    selectPlayVariant: @escaping (PlayVariant) -> Void, onToggleDanmaku: @escaping () -> Void,
    closeSheet: @escaping () -> Void
) -> some View {
    switch target {
    case .quality:
        SurfaceOnlyQualityChoicesPage(
            qualityStore: qualityStore, usesLandscapePanel: usesLandscapePanel, closeSheet: closeSheet,
            selectPlayVariant: selectPlayVariant)
    case .audio:
        SurfaceOnlyAudioChoicesPage(
            detailViewModel: detailViewModel, usesLandscapePanel: usesLandscapePanel, closeSheet: closeSheet)
    case .queue:
        SurfaceOnlyVideoListenQueuePage(
            detailViewModel: detailViewModel, usesLandscapePanel: usesLandscapePanel, closeSheet: closeSheet)
    case .sleepTimer:
        SurfaceOnlyVideoListenSleepTimerPage(
            detailViewModel: detailViewModel, usesLandscapePanel: usesLandscapePanel, closeSheet: closeSheet)
    case .danmaku:
        let page = SurfaceOnlyDanmakuSettingsPage(
            detailViewModel: detailViewModel, toggleDanmaku: onToggleDanmaku, usesLandscapePanel: usesLandscapePanel)
        if usesLandscapePanel { page.scrollContentBackground(.hidden) } else { page }
    case .danmakuStability:
        DanmakuStabilityDiagnosticsPage(
            detailViewModel: detailViewModel, playerViewModel: viewModel,
            usesLandscapePanel: usesLandscapePanel, onStartAutoClose: closeSheet)
    case .diagnosticsAndInfo:
        SurfaceOnlyPlaybackDiagnosticsAndInfoPage(
            detailViewModel: detailViewModel, viewModel: viewModel, libraryStore: libraryStore,
            usesLandscapePanel: usesLandscapePanel)
    case .recoveryTest: PlaybackRecoveryTestView(player: viewModel)
    }
}

struct SurfaceOnlyMoreControlsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(PlaybackRecoveryTestSettings.showsPlayerMenuEntryKey) private var showsRecoveryTestEntry = false
    @AppStorage(PlaybackDeveloperMenuPolicy.showsPlayerDebugEntriesKey) private var showsPlayerDebugEntries = false
    @ObservedObject var detailViewModel: VideoDetailViewModel
    @ObservedObject var viewModel: PlayerStateViewModel
    private let libraryStore: LibraryStore
    @ObservedObject var qualityStore: VideoDetailQualityControlRenderStore
    @ObservedObject private var danmakuSettingsStore: VideoDetailDanmakuSettingsRenderStore
    @ObservedObject private var subtitleStore: VideoDetailSubtitleStore
    let selectPlayVariant: (PlayVariant) -> Void
    let onToggleDanmaku: () -> Void
    let closeAction: (() -> Void)?
    @State private var destination: SurfaceOnlySettingsSubpage?
    @State private var toastMessage: String?
    init(
        detailViewModel: VideoDetailViewModel, viewModel: PlayerStateViewModel,
        qualityStore: VideoDetailQualityControlRenderStore, selectPlayVariant: @escaping (PlayVariant) -> Void,
        onToggleDanmaku: @escaping () -> Void, close: (() -> Void)? = nil
    ) {
        self.detailViewModel = detailViewModel
        self.viewModel = viewModel
        self.libraryStore = detailViewModel.libraryStore
        self.qualityStore = qualityStore
        self._danmakuSettingsStore = ObservedObject(wrappedValue: detailViewModel.danmakuSettingsRenderStore)
        self._subtitleStore = ObservedObject(wrappedValue: detailViewModel.subtitleRenderStore)
        self.selectPlayVariant = selectPlayVariant
        self.onToggleDanmaku = onToggleDanmaku
        self.closeAction = close
    }
    private func closeSheet() { if let closeAction { closeAction() } else { dismiss() } }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    PlaybackSettingsQuickActionsGrid(
                        detailViewModel: detailViewModel, viewModel: viewModel, libraryStore: libraryStore,
                        style: .sheet, danmakuEnabled: danmakuSettingsStore.isDanmakuEnabled,
                        onToggleDanmaku: onToggleDanmaku, onOpenSleepTimer: { destination = .sleepTimer },
                        onOpenQueue: { destination = .queue }, onOpenAudio: { destination = .audio },
                        onShowToast: { message in
                            if reduceMotion {
                                toastMessage = message
                            } else {
                                withAnimation(.easeInOut(duration: 0.2)) { toastMessage = message }
                            }
                        }
                    ).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                Section {
                    PlaybackSettingsInlineSelectorsCard(
                        detailViewModel: detailViewModel, viewModel: viewModel, libraryStore: libraryStore,
                        style: .sheet
                    ).listRowInsets(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
                }
                if !detailViewModel.isVideoListenModeEnabled {
                    Section("小窗与画面") {
                        PlaybackSettingsMultitaskAndCaptureRows(
                            viewModel: viewModel, libraryStore: libraryStore, usesLandscapePanel: false,
                            onShowToast: { message in
                                if reduceMotion {
                                    toastMessage = message
                                } else {
                                    withAnimation(.easeInOut(duration: 0.2)) { toastMessage = message }
                                }
                            })
                    }
                }
                Section {
                    if !detailViewModel.isVideoListenModeEnabled {
                        Button {
                            Haptics.light()
                            closeSheet()
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 220_000_000)
                                if let onCast = detailViewModel.portraitFeedTopToolbarModel.onCast {
                                    onCast()
                                } else {
                                    detailViewModel.isShowingCastSelection = true
                                }
                            }
                        } label: {
                            HStack {
                                PlaybackSettingsRowLabel(title: "投屏", systemImage: "tv.badge.wifi")
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .tint(.primary)
                        .accessibilityLabel("投屏")
                        .accessibilityIdentifier("ui.player.cast")
                        if qualityStore.hasQualityMenu {
                            portraitRow(
                                .quality, title: "清晰度", systemImage: qualityStore.qualityButtonSystemImage,
                                value: qualityStore.qualityAccessoryButtonTitle
                            ).accessibilityIdentifier("ui.player.quality")
                        }
                        if subtitleStore.selectableTracksCID == detailViewModel.selectedCID, !subtitleStore.tracks.isEmpty {
                            let activeSubtitleTitle = subtitleStore.tracks.first(where: { $0.lan == subtitleStore.selectedLan })?.lanDoc ?? "关闭"
                            Button {
                                Haptics.light()
                                closeSheet()
                                Task { @MainActor in
                                    try? await Task.sleep(nanoseconds: 220_000_000)
                                    detailViewModel.isShowingSubtitleSelection = true
                                }
                            } label: {
                                HStack {
                                    PlaybackSettingsRowLabel(title: "字幕", systemImage: "captions.bubble")
                                    Spacer()
                                    Text(activeSubtitleTitle).font(.subheadline).foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .tint(.primary)
                            .accessibilityLabel("字幕")
                            .accessibilityValue(activeSubtitleTitle)
                            .accessibilityIdentifier("ui.player.subtitle")
                        }
                        let summary = PlaybackSettingsSummaryFormatter.danmakuSummary(store: danmakuSettingsStore)
                        NavigationLink(value: SurfaceOnlySettingsSubpage.danmaku) {
                            HStack {
                                PlaybackSettingsRowLabel(title: "弹幕设置", systemImage: "text.bubble")
                                Spacer()
                                Text(summary).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }.accessibilityLabel("弹幕设置").accessibilityValue(summary)
                        if detailViewModel.isPortraitFeedPresentationActive,
                           let portraitFeed = detailViewModel.portraitFeed,
                           portraitFeed.allowsVerticalPaging
                        {
                            Picker(selection: Binding(
                                get: { libraryStore.portraitFeedVerticalOnlyEnabled },
                                set: { detailViewModel.setPortraitFeedVerticalOnly($0) }
                            )) {
                                Text("全部推荐").tag(false)
                                Text("仅竖屏视频").tag(true)
                            } label: {
                                PlaybackSettingsRowLabel(
                                    title: "视频流内容", subtitle: "切换全部推荐或仅看竖屏视频",
                                    systemImage: "rectangle.portrait")
                            }
                            .pickerStyle(.menu)
                            .accessibilityIdentifier("ui.player.portraitFeed.verticalOnly")
                            Toggle(isOn: Binding(
                                get: { libraryStore.portraitFeedAutoAdvanceEnabled },
                                set: { libraryStore.setPortraitFeedAutoAdvanceEnabled($0) }
                            )) {
                                PlaybackSettingsRowLabel(
                                    title: "播完自动切到下一条", subtitle: "关闭时按原播放顺序播放",
                                    systemImage: "forward.end.fill")
                            }.accessibilityIdentifier("ui.player.portraitFeed.autoAdvance")
                            PortraitFeedStreamSourceRow(session: portraitFeed)
                        }
                    }
                }
                Section {
                    if PlaybackDeveloperMenuPolicy.showsDebugControls(
                        showsPlayerDebugEntries: showsPlayerDebugEntries, showsRecoveryTestEntry: showsRecoveryTestEntry
                    ) && !detailViewModel.isVideoListenModeEnabled {
                        NavigationLink(value: SurfaceOnlySettingsSubpage.danmakuStability) {
                            PlaybackSettingsRowLabel(
                                title: "弹幕稳定性巡检", systemImage: "gauge.with.dots.needle.67percent")
                        }.accessibilityIdentifier("danmaku.stability.open")
                    }
                    if showsRecoveryTestEntry && !detailViewModel.isVideoListenModeEnabled {
                        NavigationLink(value: SurfaceOnlySettingsSubpage.recoveryTest) {
                            PlaybackSettingsRowLabel(title: "自动恢复测试", systemImage: "testtube.2")
                        }.accessibilityIdentifier("recovery.test.open")
                    }
                    NavigationLink(value: SurfaceOnlySettingsSubpage.diagnosticsAndInfo) {
                        HStack {
                            PlaybackSettingsRowLabel(title: "解码与播放信息", systemImage: "cpu")
                            Spacer()
                            SurfaceOnlyDiagnosticsCompactSummaryText(
                                diagnosticsStore: viewModel.diagnosticsStore,
                                isListenMode: detailViewModel.isVideoListenModeEnabled,
                                forceHardwareDecode: libraryStore.forceHardwareDecodeEnabled
                            ).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }.listStyle(.insetGrouped).listSectionSpacing(12)
                .appNativeSheetRootChrome(title: "播放设置") {
                    closeSheet()
                }.navigationDestination(for: SurfaceOnlySettingsSubpage.self) { subpage($0) }.navigationDestination(
                item: $destination
            ) { subpage($0) }
        }.playbackSettingsToastOverlay(message: $toastMessage, topPadding: 56)
            .videoDetailBelowPlayerSheetDetents(fallback: [.medium, .large]).presentationDragIndicator(.visible)
    }
    private func subpage(_ target: SurfaceOnlySettingsSubpage) -> some View {
        SurfaceOnlySettingsSubpageBottomBackContainer {
            surfaceOnlySettingsSubpageView(
                target, usesLandscapePanel: false, detailViewModel: detailViewModel, viewModel: viewModel,
                libraryStore: libraryStore, qualityStore: qualityStore, selectPlayVariant: selectPlayVariant,
                onToggleDanmaku: onToggleDanmaku, closeSheet: closeSheet
            )
        }
    }
    private func portraitRow(
        _ destination: SurfaceOnlySettingsSubpage, title: String, systemImage: String, value: String
    ) -> some View {
        NavigationLink(value: destination) {
            HStack {
                PlaybackSettingsRowLabel(title: title, systemImage: systemImage)
                Spacer()
                Text(value).foregroundStyle(.secondary)
            }
        }
    }
}

private struct SurfaceOnlySettingsSubpageBottomBackContainer<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder let content: () -> Content
    var body: some View {
        content()
            .navigationBarBackButtonHidden(true)
            .softTopScrollEdgeContainer()
            .nativeBottomScrollEdgeBlur(isEnabled: false)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    AppSheetBackButton(
                        action: { dismiss() },
                        accessibilityIdentifier: "ui.videoDetail.sheet.subpage.back"
                    )
                }
            }
            .toolbarVisibility(.hidden, for: .bottomBar)
            .applyManagedStackedBelowVideoDetents()
    }
}

struct SurfaceOnlyLandscapeMoreControlsOverlay: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(PlaybackRecoveryTestSettings.showsPlayerMenuEntryKey) private var showsRecoveryTestEntry = false
    @AppStorage(PlaybackDeveloperMenuPolicy.showsPlayerDebugEntriesKey) private var showsPlayerDebugEntries = false
    @ObservedObject var detailViewModel: VideoDetailViewModel
    @ObservedObject var viewModel: PlayerStateViewModel
    let libraryStore: LibraryStore
    @ObservedObject var qualityStore: VideoDetailQualityControlRenderStore
    @ObservedObject private var danmakuSettingsStore: VideoDetailDanmakuSettingsRenderStore
    let selectPlayVariant: (PlayVariant) -> Void
    let onToggleDanmaku: () -> Void
    let close: () -> Void
    @State private var subpage: SurfaceOnlySettingsSubpage?
    @State private var toastMessage: String?
    init(
        detailViewModel: VideoDetailViewModel, viewModel: PlayerStateViewModel, libraryStore: LibraryStore,
        qualityStore: VideoDetailQualityControlRenderStore, selectPlayVariant: @escaping (PlayVariant) -> Void,
        onToggleDanmaku: @escaping () -> Void, close: @escaping () -> Void
    ) {
        self.detailViewModel = detailViewModel
        self.viewModel = viewModel
        self.libraryStore = libraryStore
        self.qualityStore = qualityStore
        self._danmakuSettingsStore = ObservedObject(wrappedValue: detailViewModel.danmakuSettingsRenderStore)
        self.selectPlayVariant = selectPlayVariant
        self.onToggleDanmaku = onToggleDanmaku
        self.close = close
    }
    var body: some View {
        GeometryReader { proxy in
            let panelWidth = min(max(proxy.size.width * 0.40, 332), 392)
            let insets = UIApplication.shared.playbackDetailForegroundKeyWindow?.safeAreaInsets ?? .zero
            ZStack(alignment: .trailing) {
                Color.black.opacity(0.28).ignoresSafeArea().contentShape(Rectangle()).onTapGesture(perform: close)
                    .accessibilityLabel("关闭播放设置").accessibilityAddTraits(.isButton)
                panel(width: panelWidth).padding(.top, max(insets.top, 10)).padding(.bottom, max(insets.bottom, 10))
                    .padding(.trailing, max(insets.right, 10)).transition(reduceMotion ? .opacity : .move(edge: .trailing))
                    .accessibilityAddTraits(.isModal)
                    .accessibilityAction(.escape, close)
            }
        }
    }
    private func panel(width: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let usesOpaqueSurface = reduceTransparency || colorSchemeContrast == .increased
        return VStack(spacing: 0) {
            ZStack {
                Text(subpage?.title ?? "播放设置").font(.headline).foregroundStyle(.primary).lineLimit(1)
                HStack {
                    if subpage != nil {
                        headerCircleButton("chevron.left", size: 14, tint: .primary, label: "返回") { subpage = nil }
                    }
                    Spacer()
                    headerCircleButton("xmark", size: 12, tint: .secondary, label: "关闭", action: close)
                }
            }.frame(height: 48).padding(.horizontal, 7)
            Rectangle().fill(Color.white.opacity(usesOpaqueSurface ? 0.22 : 0.10)).frame(height: 0.6)
            Group {
                if let subpage {
                    surfaceOnlySettingsSubpageView(
                        subpage, usesLandscapePanel: true, detailViewModel: detailViewModel, viewModel: viewModel,
                        libraryStore: libraryStore, qualityStore: qualityStore, selectPlayVariant: selectPlayVariant,
                        onToggleDanmaku: onToggleDanmaku, closeSheet: close)
                } else {
                    rootPage
                }
            }.playbackSettingsToastOverlay(message: $toastMessage, topPadding: 8).animation(
                reduceMotion ? nil : .easeOut(duration: 0.18), value: subpage)
        }.frame(width: width).frame(maxHeight: .infinity).background {
            if usesOpaqueSurface {
                Color(white: 0.11)
            } else {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    Color.black.opacity(0.56)
                }
            }
        }.clipShape(shape).overlay {
            shape.strokeBorder(
                Color.white.opacity(usesOpaqueSurface ? 0.28 : 0.14), lineWidth: usesOpaqueSurface ? 1.1 : 0.8)
        }.shadow(
            color: .black.opacity(0.42), radius: 22, x: 0, y: 10
        ).environment(\.colorScheme, .dark)
    }
    private func headerCircleButton(
        _ systemImage: String, size: CGFloat, tint: Color, label: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage).font(.system(size: size, weight: .semibold)).frame(width: 30, height: 30)
                .background(Color.white.opacity(0.12), in: Circle()).frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(tint).accessibilityLabel(label)
    }
    private var rootPage: some View {
        ScrollView {
            VStack(spacing: 12) {
                PlaybackSettingsQuickActionsGrid(
                    detailViewModel: detailViewModel, viewModel: viewModel, libraryStore: libraryStore,
                    style: .landscapeGlass, danmakuEnabled: danmakuSettingsStore.isDanmakuEnabled,
                    onToggleDanmaku: onToggleDanmaku, onOpenSleepTimer: { subpage = .sleepTimer },
                    onOpenQueue: { subpage = .queue }, onOpenAudio: { subpage = .audio },
                    onShowToast: { message in
                        if reduceMotion {
                            toastMessage = message
                        } else {
                            withAnimation(.easeInOut(duration: 0.2)) { toastMessage = message }
                        }
                    })
                PlaybackSettingsInlineSelectorsCard(
                    detailViewModel: detailViewModel, viewModel: viewModel, libraryStore: libraryStore,
                    style: .landscapeGlass
                ).padding(12).surfaceOnlyLandscapeGlassGroup()
                if !detailViewModel.isVideoListenModeEnabled {
                    PlaybackSettingsMultitaskAndCaptureRows(
                        viewModel: viewModel, libraryStore: libraryStore, usesLandscapePanel: true,
                        onShowToast: { message in
                            if reduceMotion {
                                toastMessage = message
                            } else {
                                withAnimation(.easeInOut(duration: 0.2)) { toastMessage = message }
                            }
                        })
                    VStack(spacing: 0) {
                        if qualityStore.hasQualityMenu {
                            SurfaceOnlyLandscapeMenuRow(
                                title: "清晰度", systemImage: qualityStore.qualityButtonSystemImage,
                                accessory: qualityStore.qualityAccessoryButtonTitle, showsChevron: true
                            ) { subpage = .quality }
                            Divider().padding(.leading, 44)
                        }
                        SurfaceOnlyLandscapeMenuRow(
                            title: "弹幕设置", systemImage: "text.bubble",
                            accessory: PlaybackSettingsSummaryFormatter.danmakuSummary(store: danmakuSettingsStore),
                            showsChevron: true
                        ) { subpage = .danmaku }
                    }.surfaceOnlyLandscapeGlassGroup()
                }
                VStack(spacing: 0) {
                    if PlaybackDeveloperMenuPolicy.showsDebugControls(
                        showsPlayerDebugEntries: showsPlayerDebugEntries, showsRecoveryTestEntry: showsRecoveryTestEntry
                    ) && !detailViewModel.isVideoListenModeEnabled {
                        SurfaceOnlyLandscapeMenuRow(
                            title: "弹幕稳定性巡检", systemImage: "gauge.with.dots.needle.67percent",
                            accessory: DanmakuStabilityInspector.shared.isRunning ? "巡检中" : nil,
                            showsChevron: true
                        ) { subpage = .danmakuStability }
                        Divider().padding(.leading, 44)
                    }
                    SurfaceOnlyLandscapeDiagnosticsMenuRow(
                        diagnosticsStore: viewModel.diagnosticsStore,
                        isListenMode: detailViewModel.isVideoListenModeEnabled,
                        forceHardwareDecode: libraryStore.forceHardwareDecodeEnabled
                    ) { subpage = .diagnosticsAndInfo }
                }.surfaceOnlyLandscapeGlassGroup()
            }.padding(12)
        }
    }
}

private struct PortraitFeedStreamSourceRow: View {
    @ObservedObject var session: PortraitFeedSession
    var body: some View {
        HStack {
            PlaybackSettingsRowLabel(
                title: "推荐来源",
                subtitle: session.activeStreamSource.detailSubtitle,
                systemImage: "sparkles.tv")
            Spacer()
            Text(session.activeStreamSource.displayTitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ui.player.portraitFeed.streamSource")
    }
}
