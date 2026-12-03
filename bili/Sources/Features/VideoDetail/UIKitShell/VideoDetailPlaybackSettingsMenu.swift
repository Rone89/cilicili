import Photos
import SwiftUI
import UIKit

enum PlaybackScreenshotSaveResult {
    case saved
    case noFrame
    case permissionDenied
    case failed

    var toastMessage: String {
        switch self {
        case .saved:
            return "已保存截图到相册"
        case .noFrame:
            return "当前暂无可截取画面"
        case .permissionDenied:
            return "请在系统设置中允许保存图片到相册"
        case .failed:
            return "保存截图失败，请稍后重试"
        }
    }
}

enum PlaybackScreenshotSaver {
    @MainActor
    static func captureAndSave(from player: PlayerStateViewModel?) async -> PlaybackScreenshotSaveResult {
        guard let image = player?.captureCurrentFrameImage() else {
            return .noFrame
        }
        return await save(image)
    }

    static func save(_ image: UIImage) async -> PlaybackScreenshotSaveResult {
        let authorized = await requestAddAuthorization()
        guard authorized else { return .permissionDenied }
        let saved = await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }) { success, _ in
                continuation.resume(returning: success)
            }
        }
        return saved ? .saved : .failed
    }

    private static func requestAddAuthorization() async -> Bool {
        switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
        case .authorized, .limited:
            return true
        case .notDetermined:
            let status = await withCheckedContinuation { continuation in
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                    continuation.resume(returning: status)
                }
            }
            return status == .authorized || status == .limited
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }
}

struct PlaybackSettingsToastBanner: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.footnote.weight(.medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.82), in: Capsule())
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            .allowsHitTesting(false)
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}

enum PlaybackSettingsSurfaceStyle {
    case sheet
    case landscapeGlass

    var cardBackground: Color {
        switch self {
        case .sheet:
            return Color(.secondarySystemGroupedBackground)
        case .landscapeGlass:
            return Color.white.opacity(0.08)
        }
    }

    var cardBorder: Color {
        switch self {
        case .sheet:
            return Color.primary.opacity(0.04)
        case .landscapeGlass:
            return Color.white.opacity(0.09)
        }
    }

    var pillBackground: Color {
        switch self {
        case .sheet:
            return Color(.tertiarySystemFill)
        case .landscapeGlass:
            return Color.white.opacity(0.10)
        }
    }

    var activePillBackground: Color {
        switch self {
        case .sheet:
            return Color.accentColor.opacity(0.16)
        case .landscapeGlass:
            return Color.accentColor.opacity(0.24)
        }
    }

    var tileBackground: Color {
        switch self {
        case .sheet:
            return Color(.tertiarySystemFill)
        case .landscapeGlass:
            return Color.white.opacity(0.08)
        }
    }

    var activeTileBackground: Color {
        switch self {
        case .sheet:
            return Color.accentColor.opacity(0.14)
        case .landscapeGlass:
            return Color.accentColor.opacity(0.22)
        }
    }

    var activeTileBorder: Color {
        switch self {
        case .sheet:
            return Color.accentColor.opacity(0.32)
        case .landscapeGlass:
            return Color.accentColor.opacity(0.38)
        }
    }

    var dividerColor: Color {
        switch self {
        case .sheet:
            return Color(.separator).opacity(0.55)
        case .landscapeGlass:
            return Color.white.opacity(0.10)
        }
    }
}

struct PlaybackSettingsWrappingFlowLayout: Layout {
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 8

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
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
        return CGSize(
            width: proposal.width ?? maxRowWidth,
            height: totalHeight
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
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
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                proposal: ProposedViewSize(size)
            )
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

    static func pipAndBackgroundSummary(libraryStore: LibraryStore) -> String {
        var parts = [String]()
        if libraryStore.pictureInPictureEnabled {
            parts.append("外窗")
        }
        if libraryStore.autoPictureInPictureOnExitEnabled {
            parts.append("内窗")
        }
        if libraryStore.backgroundPlaybackEnabled {
            parts.append("后台")
        }
        return parts.isEmpty ? "已关闭" : parts.joined(separator: " · ")
    }

    static func diagnosticsCompactSummary(
        diagnostics: PlayerEngineDiagnostics,
        isListenMode: Bool,
        forceHardwareDecode: Bool
    ) -> String {
        var parts = [String]()
        if let codec = diagnostics.codec, !codec.isEmpty {
            parts.append(codec.uppercased())
        }
        if !isListenMode, let frameRate = diagnostics.frameRate, !frameRate.isEmpty {
            parts.append(frameRate)
        }
        parts.append(forceHardwareDecode ? "硬解优先" : diagnostics.decodePath.title)
        return parts.joined(separator: " · ")
    }

    static func sleepTimerTileTitle(
        option: VideoListenSleepTimerOption,
        deadline: Date?,
        now: Date
    ) -> String {
        if let deadline {
            return VideoListenSleepTimerCountdownFormatter.text(deadline: deadline, now: now)
        }
        switch option {
        case .off:
            return "定时关闭"
        case .endOfCurrent:
            return "播完本集"
        default:
            return option.title
        }
    }
}

struct PlaybackSettingsQuickActionsGrid: View {
    @ObservedObject var detailViewModel: VideoDetailViewModel
    @ObservedObject var viewModel: PlayerStateViewModel
    @ObservedObject var libraryStore: LibraryStore
    let style: PlaybackSettingsSurfaceStyle
    let danmakuEnabled: Bool
    let onToggleDanmaku: () -> Void
    let onOpenSleepTimer: () -> Void
    let onOpenQueue: () -> Void
    let onOpenAudio: () -> Void
    let onShowToast: (String) -> Void

    @State private var isCapturingScreenshot = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            if detailViewModel.isVideoListenModeEnabled {
                quickTile(
                    title: detailViewModel.isSwitchingVideoListenMode ? "切换中" : "听视频中",
                    systemImage: "headphones",
                    isActive: true,
                    isLoading: detailViewModel.isSwitchingVideoListenMode,
                    isDisabled: detailViewModel.isSwitchingVideoListenMode
                ) {
                    detailViewModel.setVideoListenModeEnabled(false)
                }

                quickTile(
                    title: "播放列表",
                    systemImage: "list.bullet",
                    isActive: false
                ) {
                    onOpenQueue()
                }

                sleepTimerTile

                quickTile(
                    title: "音质",
                    systemImage: "waveform",
                    isActive: !detailViewModel.videoListenAudioVariants.isEmpty,
                    isDisabled: detailViewModel.videoListenAudioVariants.isEmpty
                ) {
                    onOpenAudio()
                }
            } else {
                let canUseListen = detailViewModel.isVideoListenModeEnabled || detailViewModel.canUseVideoListenMode
                quickTile(
                    title: detailViewModel.isSwitchingVideoListenMode ? "切换中" : "听视频",
                    systemImage: "headphones",
                    isActive: false,
                    isLoading: detailViewModel.isSwitchingVideoListenMode,
                    isDisabled: !canUseListen || detailViewModel.isSwitchingVideoListenMode
                ) {
                    detailViewModel.setVideoListenModeEnabled(true)
                }

                quickTile(
                    title: danmakuEnabled ? "弹幕已开" : "弹幕已关",
                    systemImage: danmakuEnabled ? "text.bubble.fill" : "text.bubble",
                    isActive: danmakuEnabled
                ) {
                    onToggleDanmaku()
                }

                PlaybackSettingsWatchLaterTile(
                    detailViewModel: detailViewModel,
                    libraryStore: libraryStore,
                    style: style,
                    onShowToast: onShowToast
                )

                quickTile(
                    title: isCapturingScreenshot ? "保存中" : "截图",
                    systemImage: "camera",
                    isActive: false,
                    isLoading: isCapturingScreenshot,
                    isDisabled: isCapturingScreenshot
                ) {
                    captureScreenshot()
                }
                .accessibilityIdentifier("ui.player.screenshot")

                quickTile(
                    title: "应用外画中画",
                    systemImage: libraryStore.pictureInPictureEnabled ? "pip.fill" : "pip",
                    isActive: libraryStore.pictureInPictureEnabled
                ) {
                    libraryStore.setPictureInPictureEnabled(!libraryStore.pictureInPictureEnabled)
                }
                .sensoryFeedback(.selection, trigger: libraryStore.pictureInPictureEnabled)
                .accessibilityIdentifier("ui.player.pictureInPicture")

                quickTile(
                    title: "应用内小窗",
                    systemImage: libraryStore.autoPictureInPictureOnExitEnabled ? "rectangle.inset.bottomright.filled" : "rectangle.on.rectangle",
                    isActive: libraryStore.autoPictureInPictureOnExitEnabled
                ) {
                    libraryStore.setAutoPictureInPictureOnExitEnabled(!libraryStore.autoPictureInPictureOnExitEnabled)
                }
                .sensoryFeedback(.selection, trigger: libraryStore.autoPictureInPictureOnExitEnabled)
                .accessibilityIdentifier("ui.player.autoPictureInPictureOnExit")

                quickTile(
                    title: "后台播放",
                    systemImage: libraryStore.backgroundPlaybackEnabled ? "speaker.wave.2.fill" : "speaker.wave.2",
                    isActive: libraryStore.backgroundPlaybackEnabled
                ) {
                    let next = !libraryStore.backgroundPlaybackEnabled
                    libraryStore.setBackgroundPlaybackEnabled(next)
                    viewModel.setBackgroundPlaybackEnabled(next)
                }
                .sensoryFeedback(.selection, trigger: libraryStore.backgroundPlaybackEnabled)
                .accessibilityIdentifier("ui.player.backgroundPlayback")

                sleepTimerTile
            }
        }
    }

    private func captureScreenshot() {
        guard !isCapturingScreenshot else { return }
        isCapturingScreenshot = true
        Task { @MainActor in
            defer { isCapturingScreenshot = false }
            let result = await PlaybackScreenshotSaver.captureAndSave(from: viewModel)
            if result == .saved {
                Haptics.success()
            }
            onShowToast(result.toastMessage)
        }
    }

    @ViewBuilder
    private var sleepTimerTile: some View {
        if let deadline = detailViewModel.videoListenSleepTimerDeadline {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                quickTile(
                    title: PlaybackSettingsSummaryFormatter.sleepTimerTileTitle(
                        option: detailViewModel.videoListenSleepTimerOption,
                        deadline: deadline,
                        now: context.date
                    ),
                    systemImage: "timer",
                    isActive: true
                ) {
                    onOpenSleepTimer()
                }
            }
        } else {
            quickTile(
                title: PlaybackSettingsSummaryFormatter.sleepTimerTileTitle(
                    option: detailViewModel.videoListenSleepTimerOption,
                    deadline: nil,
                    now: .now
                ),
                systemImage: "timer",
                isActive: detailViewModel.videoListenSleepTimerOption != .off
            ) {
                onOpenSleepTimer()
            }
        }
    }

    private func quickTile(
        title: String,
        systemImage: String,
        isActive: Bool,
        isLoading: Bool = false,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button(action: action) {
            VStack(spacing: 6) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .frame(height: 18)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 18, weight: .medium))
                        .frame(height: 18)
                }

                Text(title)
                    .font(.caption2.weight(.medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            .foregroundStyle(isActive ? Color.accentColor : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background(
                isActive ? style.activeTileBackground : style.tileBackground,
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    isActive ? style.activeTileBorder : style.cardBorder,
                    lineWidth: 0.7
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
    }
}

private struct PlaybackSettingsWatchLaterTile: View {
    @ObservedObject var detailViewModel: VideoDetailViewModel
    @ObservedObject var libraryStore: LibraryStore
    @ObservedObject private var sessionStore: SessionStore
    let style: PlaybackSettingsSurfaceStyle
    let onShowToast: (String) -> Void

    @State private var isAdded: Bool?
    @State private var isBusy = false
    @State private var isLoading = false
    @State private var context: LibraryManagementContext?
    @State private var loadedIdentity: String?

    init(
        detailViewModel: VideoDetailViewModel,
        libraryStore: LibraryStore,
        style: PlaybackSettingsSurfaceStyle,
        onShowToast: @escaping (String) -> Void
    ) {
        self.detailViewModel = detailViewModel
        self.libraryStore = libraryStore
        self._sessionStore = ObservedObject(wrappedValue: detailViewModel.sessionStore)
        self.style = style
        self.onShowToast = onShowToast
    }

    private var aid: Int? {
        detailViewModel.detail.aid
    }

    private var bvid: String {
        detailViewModel.detail.bvid
    }

    private var identity: String {
        "\(aid ?? 0)-\(sessionStore.accountConfigurationVersion)-\(sessionStore.historyAccountCredentialVersion)-\(sessionStore.playbackCredentialVersion)"
    }

    private var effectiveAdded: Bool? {
        if let isAdded {
            return isAdded
        }
        guard sessionStore.isLoggedIn else { return nil }
        let snapshot = detailViewModel.api.requestSnapshot(purpose: .historyRead)
        return libraryStore.cachedWatchLaterContains(
            aid: aid,
            bvid: bvid,
            accountMID: snapshot.currentUserMID,
            credentialVersion: snapshot.playbackCredentialVersion,
            cookieHeader: snapshot.cookieHeader
        )
    }

    private var title: String {
        if isBusy { return "更新中" }
        return effectiveAdded == true ? "已加稍后再看" : "稍后再看"
    }

    private var systemImage: String {
        effectiveAdded == true ? "clock.badge.checkmark" : "clock"
    }

    private var isActive: Bool {
        effectiveAdded == true
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Button(action: performWatchLaterAction) {
            VStack(spacing: 6) {
                if isBusy || (isLoading && effectiveAdded == nil) {
                    ProgressView()
                        .controlSize(.small)
                        .frame(height: 18)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 18, weight: .medium))
                        .frame(height: 18)
                }

                Text(title)
                    .font(.caption2.weight(.medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            .foregroundStyle(isActive ? Color.accentColor : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background(isActive ? style.activeTileBackground : style.tileBackground, in: shape)
            .overlay {
                shape.strokeBorder(isActive ? style.activeTileBorder : style.cardBorder, lineWidth: 0.7)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(isBusy || aid == nil)
        .opacity(aid == nil ? 0.45 : 1)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityValue(isActive ? "已加入" : "未加入")
        .accessibilityIdentifier("ui.player.watchLater")
        .task(id: "\(identity)-\(libraryStore.accountWatchLaterChangeRevision)") {
            while isBusy || isLoading {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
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
                await toggleWatchLater(aid: aid, currentAdded: currentAdded, context: context, operationIdentity: operationIdentity)
            }
            return
        }

        let wasVisiblySelected = effectiveAdded == true
        let operationIdentity = identity
        isBusy = true
        Task {
            defer { isBusy = false }
            while isLoading {
                do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
            }
            if loadedIdentity != operationIdentity || context == nil || isAdded == nil {
                await load(preservingVisibleState: effectiveAdded != nil, reportError: true)
            }
            guard operationIdentity == identity,
                  loadedIdentity == operationIdentity,
                  let resolvedContext = context,
                  let resolvedAdded = isAdded
            else { return }

            if resolvedAdded && !wasVisiblySelected {
                Haptics.light()
                onShowToast("已在稍后再看中")
                return
            }
            await toggleWatchLater(
                aid: aid,
                currentAdded: resolvedAdded,
                context: resolvedContext,
                operationIdentity: operationIdentity
            )
        }
    }

    private func toggleWatchLater(
        aid: Int,
        currentAdded: Bool,
        context: LibraryManagementContext,
        operationIdentity: String
    ) async {
        do {
            let nextAdded = !currentAdded
            try await detailViewModel.api.setWatchLater(aid: aid, added: nextAdded, context: context)
            guard operationIdentity == identity,
                  await detailViewModel.api.isCurrentLibraryContext(context) else { return }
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
            if !preservingVisibleState {
                isAdded = effectiveAdded
            }
        }
        guard sessionStore.isLoggedIn, let aid, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let context = try await detailViewModel.api.libraryManagementContext(purpose: .historyRead)
            let entries = try await detailViewModel.api.fetchAccountWatchLater()
            guard !Task.isCancelled,
                  readIdentity == identity,
                  await detailViewModel.api.isCurrentLibraryContext(context) else { return }
            self.context = context
            self.isAdded = entries.contains { Self.matchesWatchLaterEntry($0, aid: aid, bvid: bvid) }
            self.loadedIdentity = readIdentity
        } catch {
            if reportError, readIdentity == identity {
                onShowToast(error.localizedDescription)
            }
        }
    }

    private static func matchesWatchLaterEntry(_ entry: AccountVideoEntry, aid: Int, bvid: String) -> Bool {
        if let entryAID = entry.aid, entryAID == aid {
            return true
        }
        let normalizedTarget = bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedEntry = entry.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        return !normalizedTarget.isEmpty
            && !normalizedEntry.isEmpty
            && normalizedEntry.caseInsensitiveCompare(normalizedTarget) == .orderedSame
    }
}

struct PlaybackSettingsInlineSelectorsCard: View {
    @ObservedObject var detailViewModel: VideoDetailViewModel
    @ObservedObject var viewModel: PlayerStateViewModel
    @ObservedObject var libraryStore: LibraryStore
    let style: PlaybackSettingsSurfaceStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            speedSection

            Rectangle()
                .fill(style.dividerColor)
                .frame(height: 0.5)

            playbackOrderSection
        }
    }

    private var speedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("播放倍速")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(viewModel.playbackRate.title)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.accentColor)
            }

            HStack(spacing: 6) {
                ForEach(BiliPlaybackRate.allCases) { rate in
                    let isSelected = viewModel.playbackRate == rate
                    Button {
                        viewModel.setPlaybackRate(rate)
                    } label: {
                        Text(rate.title)
                            .font(.footnote.weight(isSelected ? .semibold : .regular))
                            .monospacedDigit()
                            .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 32)
                            .background(
                                isSelected ? style.activeTileBackground : style.pillBackground,
                                in: Capsule()
                            )
                            .overlay {
                                Capsule().strokeBorder(
                                    isSelected ? style.activeTileBorder : .clear,
                                    lineWidth: 0.7
                                )
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(rate.title)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .sensoryFeedback(.selection, trigger: viewModel.playbackRate)
        }
    }

    private var playbackOrderSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if detailViewModel.isVideoListenModeEnabled {
                HStack {
                    Text("播放顺序")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(libraryStore.videoListenPlaybackOrder.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                PlaybackSettingsWrappingFlowLayout(spacing: 7, rowSpacing: 7) {
                    ForEach(VideoListenPlaybackOrder.allCases) { order in
                        let isSelected = libraryStore.videoListenPlaybackOrder == order
                        orderChip(title: order.title, isSelected: isSelected) {
                            libraryStore.setVideoListenPlaybackOrder(order)
                        }
                    }
                }
                .sensoryFeedback(.selection, trigger: libraryStore.videoListenPlaybackOrder)
                .accessibilityIdentifier("ui.player.playbackOrder")
            } else {
                HStack {
                    Text("播放顺序")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(libraryStore.videoPlaybackOrder.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                PlaybackSettingsWrappingFlowLayout(spacing: 7, rowSpacing: 7) {
                    ForEach(VideoPlaybackOrder.allCases) { order in
                        let isSelected = libraryStore.videoPlaybackOrder == order
                        orderChip(title: order.title, isSelected: isSelected) {
                            libraryStore.setVideoPlaybackOrder(order)
                        }
                    }
                }
                .sensoryFeedback(.selection, trigger: libraryStore.videoPlaybackOrder)
                .accessibilityIdentifier("ui.player.playbackOrder")
            }
        }
    }

    private func orderChip(
        title: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(
                    isSelected ? style.activeTileBackground : style.pillBackground,
                    in: Capsule()
                )
                .overlay {
                    Capsule().strokeBorder(
                        isSelected ? style.activeTileBorder : .clear,
                        lineWidth: 0.7
                    )
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct SurfaceOnlyPlaybackDiagnosticsAndInfoPage: View {
    @ObservedObject var detailViewModel: VideoDetailViewModel
    @ObservedObject var viewModel: PlayerStateViewModel
    @ObservedObject var libraryStore: LibraryStore
    let usesLandscapePanel: Bool

    var body: some View {
        if usesLandscapePanel {
            ScrollView {
                VStack(spacing: 12) {
                    VStack(spacing: 0) {
                        SurfaceOnlyLandscapeInfoRow(
                            title: mediaFormatLabel,
                            systemImage: mediaFormatSystemImage,
                            value: videoFormatTitle
                        )

                        Divider().padding(.leading, 44)

                        SurfaceOnlyLandscapeInfoRow(
                            title: "解码路径",
                            systemImage: "cpu",
                            value: decodeTitle
                        )

                        Divider().padding(.leading, 44)

                        SurfaceOnlyLandscapeInfoRow(
                            title: "动态范围",
                            systemImage: "sparkles.tv",
                            value: dynamicRangeTitle
                        )
                    }
                    .surfaceOnlyLandscapeGlassGroup()

                    VStack(spacing: 0) {
                        SurfaceOnlyLandscapeToggleRow(
                            title: "硬解优先",
                            systemImage: "cpu",
                            accessory: nil,
                            isOn: forceHardwareDecodeBinding
                        )

                        Divider().padding(.leading, 44)

                        SurfaceOnlyLandscapeToggleRow(
                            title: "播放性能诊断",
                            systemImage: "waveform.path.ecg.rectangle",
                            accessory: nil,
                            isOn: performanceOverlayBinding
                        )

                        Divider().padding(.leading, 44)

                        SurfaceOnlyLandscapeToggleRow(
                            title: "播放控件边缘遮罩",
                            systemImage: "rectangle.topthird.inset.filled",
                            accessory: nil,
                            isOn: edgeScrimBinding
                        )
                    }
                    .surfaceOnlyLandscapeGlassGroup()
                }
                .padding(12)
            }
        } else {
            Form {
                Section("当前流媒体信息") {
                    LabeledContent(mediaFormatLabel, value: videoFormatTitle)
                    LabeledContent("解码路径", value: decodeTitle)
                    LabeledContent("动态范围", value: dynamicRangeTitle)
                }

                Section("解码与调试选项") {
                    Toggle(isOn: forceHardwareDecodeBinding) {
                        Label("硬解优先", systemImage: "cpu")
                    }

                    Toggle(isOn: performanceOverlayBinding) {
                        Label("播放性能诊断", systemImage: "waveform.path.ecg.rectangle")
                    }

                    Toggle(isOn: edgeScrimBinding) {
                        Label("播放控件边缘遮罩", systemImage: "rectangle.topthird.inset.filled")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("解码与播放信息")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var forceHardwareDecodeBinding: Binding<Bool> {
        Binding(
            get: { libraryStore.forceHardwareDecodeEnabled },
            set: { libraryStore.setForceHardwareDecodeEnabled($0) }
        )
    }

    private var performanceOverlayBinding: Binding<Bool> {
        Binding(
            get: { libraryStore.playerPerformanceOverlayEnabled },
            set: { libraryStore.setPlayerPerformanceOverlayEnabled($0) }
        )
    }

    private var edgeScrimBinding: Binding<Bool> {
        Binding(
            get: { libraryStore.playerControlEdgeScrimEnabled },
            set: { libraryStore.setPlayerControlEdgeScrimEnabled($0) }
        )
    }

    private var decodeTitle: String {
        SurfaceOnlyPlaybackFormatText.decodeTitle(for: viewModel.engineDiagnostics)
    }

    private var videoFormatTitle: String {
        SurfaceOnlyPlaybackFormatText.videoFormatTitle(for: viewModel.engineDiagnostics)
    }

    private var dynamicRangeTitle: String {
        SurfaceOnlyPlaybackFormatText.dynamicRangeDisplayTitle(for: viewModel.engineDiagnostics.dynamicRange)
    }

    private var mediaFormatLabel: String {
        detailViewModel.isVideoListenModeEnabled ? "音频格式" : "视频格式"
    }

    private var mediaFormatSystemImage: String {
        detailViewModel.isVideoListenModeEnabled ? "waveform" : "film"
    }
}
