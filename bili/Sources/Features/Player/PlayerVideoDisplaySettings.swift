import AVFoundation
import Combine
import SwiftUI
import UIKit

nonisolated enum PlayerVideoAspectMode: String, CaseIterable, Identifiable, Equatable, Sendable {
    case fit
    case stretch
    case fill

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fit: "适应"
        case .stretch: "拉伸"
        case .fill: "填充"
        }
    }

    var accessibilityDescription: String {
        switch self {
        case .fit: "适应画面，保持原比例完整显示"
        case .stretch: "拉伸画面，铺满整个显示区域"
        case .fill: "填充画面，等比放大裁边铺满"
        }
    }

    var systemImage: String {
        switch self {
        case .fit: "aspectratio"
        case .stretch: "arrow.up.left.and.arrow.down.right"
        case .fill: "rectangle.arrowtriangle.2.outward"
        }
    }

    var videoGravity: AVLayerVideoGravity {
        switch self {
        case .fit: .resizeAspect
        case .stretch: .resize
        case .fill: .resizeAspectFill
        }
    }

    init(videoGravity: AVLayerVideoGravity) {
        switch videoGravity {
        case .resize:
            self = .stretch
        case .resizeAspectFill:
            self = .fill
        default:
            self = .fit
        }
    }
}

nonisolated struct PlayerVideoMirrorTransform: Equatable, Hashable, Sendable {
    var isMirroredHorizontally = false
    var isMirroredVertically = false

    static let identity = Self()

    var isActive: Bool { isMirroredHorizontally || isMirroredVertically }
    var scaleX: CGFloat { isMirroredHorizontally ? -1 : 1 }
    var scaleY: CGFloat { isMirroredVertically ? -1 : 1 }

    var affineTransform: CGAffineTransform {
        isActive ? CGAffineTransform(scaleX: scaleX, y: scaleY) : .identity
    }

    var summaryTitle: String {
        switch (isMirroredHorizontally, isMirroredVertically) {
        case (false, false): "正常"
        case (true, false): "左右镜像"
        case (false, true): "上下镜像"
        case (true, true): "左右 + 上下"
        }
    }

    mutating func toggleHorizontal() { isMirroredHorizontally.toggle() }
    mutating func toggleVertical() { isMirroredVertically.toggle() }
    mutating func reset() {
        isMirroredHorizontally = false
        isMirroredVertically = false
    }
}

nonisolated enum PlayerFullscreenScreenLockPolicy {
    static let unlockButtonAutoHideNanoseconds: UInt64 = 3_000_000_000

    static func allowsSurfaceControlGestures(isLocked: Bool) -> Bool { !isLocked }
    static func allowsFullscreenInteractiveDismiss(isLocked: Bool) -> Bool { !isLocked }
    static func allowsAutoOrientationExit(isLocked: Bool) -> Bool { !isLocked }

    static func shouldResetLock(isFullscreenActive: Bool, isAudioOnlyPlayback: Bool) -> Bool {
        !isFullscreenActive || isAudioOnlyPlayback
    }

    static func trailingInset(
        containerSize: CGSize,
        trailingSafeInset: CGFloat,
        isLandscape: Bool,
        edgePadding: CGFloat = 14
    ) -> CGFloat {
        let safeTrailing = max(trailingSafeInset, 0)
        guard isLandscape, containerSize.width > containerSize.height, containerSize.height > 1 else {
            return max(safeTrailing, 12) + 8
        }
        let centered16By9Width = min(containerSize.width, containerSize.height * (16.0 / 9.0))
        let videoSideInset = max(0, (containerSize.width - centered16By9Width) / 2)
        return max(videoSideInset, safeTrailing) + edgePadding
    }
}

@MainActor final class PlayerFullscreenScreenLockModel: ObservableObject {
    @Published private(set) var isUnlockButtonVisible = false
    private var autoHideTask: Task<Void, Never>?

    deinit { autoHideTask?.cancel() }

    func showUnlockButtonAndScheduleAutoHide(animated: Bool = true) {
        autoHideTask?.cancel()
        autoHideTask = nil
        setUnlockButtonVisible(true, animated: animated)
        guard !UIAccessibility.isVoiceOverRunning, !UIAccessibility.isSwitchControlRunning else { return }
        autoHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: PlayerFullscreenScreenLockPolicy.unlockButtonAutoHideNanoseconds)
            guard let self, !Task.isCancelled else { return }
            self.autoHideTask = nil
            guard !UIAccessibility.isVoiceOverRunning, !UIAccessibility.isSwitchControlRunning else { return }
            self.setUnlockButtonVisible(false, animated: true)
        }
    }

    func toggleUnlockButtonVisibility() {
        if isUnlockButtonVisible {
            hideUnlockButton(animated: true)
        } else {
            showUnlockButtonAndScheduleAutoHide(animated: true)
        }
    }

    func hideUnlockButton(animated: Bool = true) {
        autoHideTask?.cancel()
        autoHideTask = nil
        setUnlockButtonVisible(false, animated: animated)
    }

    func reset() {
        hideUnlockButton(animated: false)
    }

    private func setUnlockButtonVisible(_ visible: Bool, animated: Bool) {
        guard isUnlockButtonVisible != visible else { return }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            withAnimation(.easeInOut(duration: 0.2)) { isUnlockButtonVisible = visible }
        } else {
            isUnlockButtonVisible = visible
        }
    }
}

struct PlayerVideoDisplaySelectorsSection: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var viewModel: PlayerStateViewModel
    let style: PlaybackSettingsSurfaceStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            aspectModeSection
            Rectangle().fill(style.dividerColor).frame(height: 0.5)
            mirrorSection
        }
    }

    private var aspectModeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("画面尺寸").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Text(viewModel.videoAspectMode.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appTintColor)
            }
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    PlaybackSettingsWrappingFlowLayout(spacing: 7, rowSpacing: 7) {
                        ForEach(PlayerVideoAspectMode.allCases) { mode in
                            aspectPillButton(mode: mode, expandsHorizontally: false)
                        }
                    }
                } else {
                    HStack(spacing: 6) {
                        ForEach(PlayerVideoAspectMode.allCases) { mode in
                            aspectPillButton(mode: mode, expandsHorizontally: true)
                        }
                    }
                }
            }
            .sensoryFeedback(.selection, trigger: viewModel.videoAspectMode)
            .accessibilityIdentifier("ui.player.aspectMode")
        }
    }

    private func aspectPillButton(mode: PlayerVideoAspectMode, expandsHorizontally: Bool) -> some View {
        let isSelected = viewModel.videoAspectMode == mode
        return Button {
            viewModel.setVideoAspectMode(mode)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: mode.systemImage)
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
                Text(mode.title)
                    .font(.footnote.weight(isSelected ? .semibold : .regular))
            }
            .foregroundStyle(isSelected ? appTintColor : Color.primary)
            .padding(.horizontal, expandsHorizontally ? 6 : 12)
            .padding(.vertical, 6)
            .frame(
                maxWidth: expandsHorizontally ? .infinity : nil,
                minHeight: PlaybackSettingsLayoutPolicy.selectorPillMinHeight
            )
            .background(
                isSelected ? style.activeTileBackground(tint: appTintColor) : style.pillBackground,
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(
                    isSelected ? style.activeTileBorder(tint: appTintColor) : .clear,
                    lineWidth: 0.7
                )
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.accessibilityDescription)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("ui.player.aspectMode.\(mode.rawValue)")
    }

    private var mirrorSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("画面镜像").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                if viewModel.videoMirrorTransform.isActive {
                    Button("还原") {
                        viewModel.resetVideoMirrorTransform()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appTintColor)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("ui.player.mirror.reset")
                } else {
                    Text(viewModel.videoMirrorTransform.summaryTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    PlaybackSettingsWrappingFlowLayout(spacing: 7, rowSpacing: 7) {
                        mirrorToggleButton(
                            title: "左右镜像",
                            systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                            isActive: viewModel.videoMirrorTransform.isMirroredHorizontally,
                            identifier: "ui.player.mirror.horizontal",
                            expandsHorizontally: false
                        ) { viewModel.toggleHorizontalMirror() }
                        mirrorToggleButton(
                            title: "上下镜像",
                            systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down",
                            isActive: viewModel.videoMirrorTransform.isMirroredVertically,
                            identifier: "ui.player.mirror.vertical",
                            expandsHorizontally: false
                        ) { viewModel.toggleVerticalMirror() }
                    }
                } else {
                    HStack(spacing: 8) {
                        mirrorToggleButton(
                            title: "左右镜像",
                            systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                            isActive: viewModel.videoMirrorTransform.isMirroredHorizontally,
                            identifier: "ui.player.mirror.horizontal",
                            expandsHorizontally: true
                        ) { viewModel.toggleHorizontalMirror() }
                        mirrorToggleButton(
                            title: "上下镜像",
                            systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down",
                            isActive: viewModel.videoMirrorTransform.isMirroredVertically,
                            identifier: "ui.player.mirror.vertical",
                            expandsHorizontally: true
                        ) { viewModel.toggleVerticalMirror() }
                    }
                }
            }
            .sensoryFeedback(.selection, trigger: viewModel.videoMirrorTransform)
        }
    }

    private func mirrorToggleButton(
        title: String,
        systemImage: String,
        isActive: Bool,
        identifier: String,
        expandsHorizontally: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.footnote.weight(isActive ? .semibold : .regular))
            }
            .foregroundStyle(isActive ? appTintColor : Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(
                maxWidth: expandsHorizontally ? .infinity : nil,
                minHeight: PlaybackSettingsLayoutPolicy.selectorPillMinHeight
            )
            .background(
                isActive ? style.activeTileBackground(tint: appTintColor) : style.pillBackground,
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(
                    isActive ? style.activeTileBorder(tint: appTintColor) : .clear,
                    lineWidth: 0.7
                )
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isActive ? "已开启" : "已关闭")
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

struct PlayerFullscreenScreenLockOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.playerNativeControlMetrics) private var metrics
    let isFullscreenActive: Bool
    let isLocked: Bool
    let isUnlockButtonVisible: Bool
    let showsPlaybackControls: Bool
    let playbackControlsOpacity: Double
    let playbackControlsAllowsHitTesting: Bool
    let onToggleLock: () -> Void

    private var trailingSafeInset: CGFloat {
        guard isFullscreenActive,
              let insets = UIApplication.shared.playbackDetailForegroundKeyWindow?.safeAreaInsets
        else { return 0 }
        return max(insets.right, 0)
    }

    private var shouldRenderButton: Bool {
        guard isFullscreenActive else { return false }
        if isLocked {
            return isUnlockButtonVisible || UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
        }
        return showsPlaybackControls
    }

    private var buttonOpacity: Double {
        if isLocked { return shouldRenderButton ? 1 : 0 }
        return playbackControlsOpacity
    }

    private var buttonAllowsHitTesting: Bool {
        if isLocked { return shouldRenderButton }
        return showsPlaybackControls && playbackControlsAllowsHitTesting
    }

    var body: some View {
        GeometryReader { proxy in
            let isLandscape = proxy.size.width > proxy.size.height
            let trailingPadding = PlayerFullscreenScreenLockPolicy.trailingInset(
                containerSize: proxy.size,
                trailingSafeInset: trailingSafeInset,
                isLandscape: isLandscape
            )
            ZStack(alignment: .trailing) {
                if shouldRenderButton {
                    Button(action: onToggleLock) {
                        Image(systemName: isLocked ? "lock.fill" : "lock.open")
                            .font(.system(size: max(metrics.iconSize + 1, 15), weight: .semibold))
                            .foregroundStyle(isLocked ? appTintColor : Color.white)
                            .frame(width: max(metrics.controlHeight, 40), height: max(metrics.controlHeight, 40))
                    }
                    .biliPlayerCompactGlassCircle(metrics: metrics)
                    .padding(.trailing, trailingPadding)
                    .opacity(buttonOpacity)
                    .allowsHitTesting(buttonAllowsHitTesting)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.92)))
                    .accessibilityLabel(isLocked ? "解除屏幕锁定" : "锁定屏幕")
                    .accessibilityHint(isLocked ? "轻点恢复全屏控制与手势" : "轻点锁定全屏，防止误触")
                    .accessibilityValue(isLocked ? "已锁定" : "未锁定")
                    .accessibilityIdentifier("ui.player.fullscreenLock")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isLocked)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: shouldRenderButton)
    }
}
