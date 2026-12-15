import Combine
import CoreGraphics
import Foundation
import SwiftUI
import UIKit

@MainActor struct LivePlaybackDiagnosticsSheet: View {
    @ObservedObject var viewModel: LiveRoomViewModel
    var embedsNavigationStack = true
    @ObservedObject private var performanceStore = PlayerPerformanceStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var didCopyDiagnostics = false
    private var metricsID: String { "live-\(viewModel.roomID)" }
    private var performanceSession: PlayerPerformanceSession? { performanceStore.session(for: metricsID) }
    private var currentCandidate: LiveStreamURLCandidate? {
        viewModel.streamCandidates.indices.contains(viewModel.currentCandidateIndex)
            ? viewModel.streamCandidates[viewModel.currentCandidateIndex] : nil
    }
    var body: some View {
        if embedsNavigationStack {
            NavigationStack {
                diagnosticsForm.appNativeSheetRootChrome(title: "直播播放诊断") {
                    dismiss()
                } trailing: {
                    copyButton
                }
            }
        } else {
            diagnosticsForm.appNativeSheetSubpageChrome(title: "直播播放诊断") {
                dismiss()
            } trailing: {
                copyButton
            }
        }
    }
    private var copyButton: some View {
        Button {
            UIPasteboard.general.string = LivePlaybackDiagnosticsTextBuilder(
                viewModel: viewModel, performanceSession: performanceSession
            ).text
            didCopyDiagnostics = true
        } label: {
            Image(systemName: "doc.on.doc")
        }.tint(.primary).accessibilityLabel("复制直播播放诊断")
    }
    private var diagnosticsForm: some View {
        Form {
                if didCopyDiagnostics {
                    Section { Label("诊断信息已复制", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                }
                Section("当前直播") {
                    row("直播间", value: viewModel.title)
                    row("房间号", value: String(viewModel.roomID), monospaced: true)
                    row("加载状态", value: viewModel.state.liveDiagnosticsTitle)
                    row("当前线路", value: viewModel.currentStreamTitle ?? "未确定")
                    row("候选线路", value: currentCandidate == nil
                            ? "未确定" : "\(viewModel.currentCandidateIndex + 1) / \(viewModel.streamCandidates.count)",
                        monospaced: true)
                    row("慢启动换线", value: viewModel.slowStartupRouteSwitchStatus)
                    if let currentCandidate {
                        row("节点", value: currentCandidate.url.host ?? "未确定", monospaced: true)
                        row("协议", value: currentCandidate.protocolName ?? "未确定", monospaced: true)
                        row("封装", value: currentCandidate.formatName ?? "未确定", monospaced: true)
                        row("编码", value: currentCandidate.codecName ?? "未确定", monospaced: true)
                    }
                    if let streamFallbackMessage = viewModel.streamFallbackMessage {
                        row("切换提示", value: streamFallbackMessage)
                    }
                }
                Section("候选线路") {
                    if viewModel.streamCandidates.isEmpty {
                        ContentUnavailableView("等待线路信息", systemImage: "point.3.connected.trianglepath.dotted",
                            description: Text("取流完成后会显示官方返回的候选节点。"))
                    } else {
                        ForEach(Array(viewModel.streamCandidates.enumerated()), id: \.offset) { entry in
                            row(
                                "线路 \(entry.offset + 1)\(entry.offset == viewModel.currentCandidateIndex ? "（当前）" : "")",
                                value: liveCandidateDiagnosticsSummary(entry.element), monospaced: true)
                        }
                    }
                }
                Section("播放器") {
                    if let playerViewModel = viewModel.playerViewModel {
                        LivePlaybackDiagnosticsPlayerRows(playerViewModel: playerViewModel)
                    } else {
                        ContentUnavailableView(
                            "等待播放器", systemImage: "play.rectangle", description: Text("直播流尚未创建或已停止。"))
                    }
                }
                Section("性能记录") { performanceRows }
                Section("旋转") { LivePlaybackDiagnosticsRotationRows(state: viewModel.liveRotationSurfaceAlignmentState) }
                Section("弹幕") { LivePlaybackDiagnosticsDanmakuRows(store: viewModel.liveDanmakuRenderStore) }
            }
    }
    @ViewBuilder private var performanceRows: some View {
        if let session = performanceSession {
            row("总首帧", value: msText(session.firstFrameTotalMilliseconds), monospaced: true)
            row("播放器首帧", value: msText(session.firstFramePlayerMilliseconds), monospaced: true)
            row("取流", value: msText(session.playURLMilliseconds), monospaced: true)
            row("准备", value: msText(session.prepareMilliseconds), monospaced: true)
            row("缓冲", value: "\(session.bufferCount) 次", monospaced: true)
            if let accessLogMessage = session.accessLogMessage {
                row("AccessLog", value: accessLogMessage, monospaced: true)
            }
            if let networkMessage = session.networkMessage { row("播放反馈", value: networkMessage, monospaced: true) }
            if let failureMessage = session.failureMessage { row("失败", value: failureMessage) }
        } else {
            ContentUnavailableView(
                "等待性能事件", systemImage: "chart.xyaxis.line", description: Text("开始加载直播后会自动写入首帧和缓冲数据。"))
        }
    }
    private func row(_ title: String, value: String, monospaced: Bool = false) -> some View {
        LivePlaybackDiagnosticsRow(title, value: value, monospaced: monospaced)
    }
}

private func msText(_ value: Int?) -> String { PlayerPerformanceCopyTextFormatter.millisecondsText(value) }

private func livePresentationSizeText(_ size: CGSize) -> String {
    size.width > 0 && size.height > 0 ? "\(Int(size.width.rounded()))x\(Int(size.height.rounded()))" : "-"
}

private struct LivePlaybackDiagnosticsPlayerRows: View {
    @ObservedObject var playerViewModel: PlayerStateViewModel
    var body: some View {
        let diagnostics = playerViewModel.engineDiagnostics
        let spec = [diagnostics.codec, diagnostics.resolution, diagnostics.frameRate.map { "\($0) fps" },
            diagnostics.dynamicRange.rawValue.uppercased(), ].compactMap { $0?.nilIfEmpty }.joined(separator: " · ")
        LivePlaybackDiagnosticsRow("阶段", value: playerViewModel.playbackPhase.diagnosticTitle)
        LivePlaybackDiagnosticsRow("首帧", value: msText(playerViewModel.firstFrameElapsedMilliseconds), monospaced: true)
        LivePlaybackDiagnosticsRow("Prepare", value: msText(playerViewModel.prepareElapsedMilliseconds), monospaced: true)
        LivePlaybackDiagnosticsRow("缓冲", value: "\(playerViewModel.bufferingCount) 次", monospaced: true)
        LivePlaybackDiagnosticsRow(
            "最近缓冲", value: msText(playerViewModel.lastBufferingElapsedMilliseconds), monospaced: true)
        LivePlaybackDiagnosticsRow("播放器", value: diagnostics.engineName)
        LivePlaybackDiagnosticsRow("播放链路", value: diagnostics.playbackPipeline.title)
        LivePlaybackDiagnosticsRow("解码", value: diagnostics.decodePath.title)
        LivePlaybackDiagnosticsRow("规格", value: spec, monospaced: true)
        LivePlaybackDiagnosticsRow(
            "实际画幅", value: livePresentationSizeText(playerViewModel.videoPresentationSize), monospaced: true)
        LivePlaybackDiagnosticsRow("视频节点", value: diagnostics.sourceVideoHost ?? "未确定", monospaced: true)
        LivePlaybackDiagnosticsRow("音频节点", value: diagnostics.sourceAudioHost ?? "未确定", monospaced: true)
        if let errorMessage = playerViewModel.errorMessage { LivePlaybackDiagnosticsRow("错误", value: errorMessage) }
    }
}

private struct LivePlaybackDiagnosticsDanmakuRows: View {
    @ObservedObject var store: LiveDanmakuRenderStore
    var body: some View {
        LivePlaybackDiagnosticsRow("开关", value: store.isEnabled ? "已开启" : "已关闭")
        LivePlaybackDiagnosticsRow("连接", value: store.connectionPhase.title)
        LivePlaybackDiagnosticsRow("聊天消息", value: "\(store.chatItems.count) 条", monospaced: true)
        LivePlaybackDiagnosticsRow("屏幕弹幕", value: "\(store.items.count) 条", monospaced: true)
        LivePlaybackDiagnosticsRow(
            "历史", value: store.isLoadingHistory ? "加载中" : (store.historyError != nil ? "失败" : "已完成"))
        if let connectionError = store.connectionError { LivePlaybackDiagnosticsRow("连接错误", value: connectionError) }
        if let historyError = store.historyError { LivePlaybackDiagnosticsRow("历史错误", value: historyError) }
    }
}

private struct LivePlaybackDiagnosticsRotationRows: View {
    @ObservedObject var state: LiveRotationSurfaceAlignmentState
    var body: some View {
        let snapshot = state.snapshot
        LivePlaybackDiagnosticsRow("旋转保护", value: "固定开启")
        LivePlaybackDiagnosticsRow("状态", value: snapshot.isBareSurfaceTransitionActive ? "旋转中，叠层暂存" : "运行中")
        LivePlaybackDiagnosticsRow("真实画幅", value: snapshot.presentationSizeText, monospaced: true)
        LivePlaybackDiagnosticsRow(
            "画幅比", value: snapshot.videoAspectRatio.map { String(format: "%.3f", Double($0)) } ?? "-", monospaced: true)
        LivePlaybackDiagnosticsRow("旋转次数", value: "\(snapshot.rotationTransitionCount)", monospaced: true)
        LivePlaybackDiagnosticsRow("最近暂存", value: msText(
                snapshot.lastBareSurfaceDurationMilliseconds > 0 ? snapshot.lastBareSurfaceDurationMilliseconds : nil),
            monospaced: true)
        LivePlaybackDiagnosticsRow("屏幕弹幕暂存", value: "\(snapshot.overlayDeferredCount)", monospaced: true)
        LivePlaybackDiagnosticsRow("屏幕弹幕合并", value: "\(snapshot.overlayFlushCount)", monospaced: true)
        LivePlaybackDiagnosticsRow("聊天暂存", value: "\(snapshot.chatDeferredCount)", monospaced: true)
        LivePlaybackDiagnosticsRow("聊天合并", value: "\(snapshot.chatFlushCount)", monospaced: true)
        LivePlaybackDiagnosticsRow("最近事件", value: snapshot.lastEvent)
    }
}

private struct LivePlaybackDiagnosticsRow: View {
    let title, value: String
    var monospaced = false
    init(_ title: String, value: String, monospaced: Bool = false) {
        self.title = title
        self.value = value
        self.monospaced = monospaced
    }
    var body: some View {
        LabeledContent(title) {
            Text(value).font(monospaced ? .body.monospaced() : .body).foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing).lineLimit(4)
        }
    }
}

@MainActor struct LivePlaybackDiagnosticsTextBuilder {
    let viewModel: LiveRoomViewModel
    let performanceSession: PlayerPerformanceSession?
    var text: String {
        let metricsID = "live-\(viewModel.roomID)"
        let candidate = viewModel.streamCandidates.indices.contains(viewModel.currentCandidateIndex)
            ? viewModel.streamCandidates[viewModel.currentCandidateIndex] : nil
        let candidatePos =
            candidate == nil ? "-" : "\(viewModel.currentCandidateIndex + 1)/\(viewModel.streamCandidates.count)"
        let danmakuStore = viewModel.liveDanmakuRenderStore
        var lines = [
            "CiliCili 直播播放诊断", "generated: \(Self.dateFormatter.string(from: Date()))", "metricsID: \(metricsID)",
            "roomID: \(viewModel.roomID)", "title: \(sanitized(viewModel.title))",
            "loadState: \(viewModel.state.liveDiagnosticsTitle)",
            "currentStream: \(viewModel.currentStreamTitle ?? "-")", "candidate: \(candidatePos)",
            "sourceHost: \(candidate?.url.host ?? "-")", "protocol: \(candidate?.protocolName ?? "-")",
            "format: \(candidate?.formatName ?? "-")", "codec: \(candidate?.codecName ?? "-")",
            "quality: \(candidate?.currentQN.map(String.init) ?? "-")",
            "slowStartupRouteSwitch: \(sanitized(viewModel.slowStartupRouteSwitchStatus))", "candidates:", ]
        if viewModel.streamCandidates.isEmpty {
            lines.append("  -")
        } else {
            for (index, item) in viewModel.streamCandidates.enumerated() {
                let selected = index == viewModel.currentCandidateIndex ? " selected" : ""
                lines.append("  \(index + 1): \(liveCandidateDiagnosticsSummary(item))\(selected)")
            }
        }
        if let playerViewModel = viewModel.playerViewModel {
            let diagnostics = playerViewModel.engineDiagnostics
            lines += ["playerState: \(playerViewModel.playbackPhase.diagnosticTitle)",
                "playerFirstFrame: \(msText(playerViewModel.firstFrameElapsedMilliseconds))",
                "prepare: \(msText(playerViewModel.prepareElapsedMilliseconds))",
                "bufferingCount: \(playerViewModel.bufferingCount)",
                "lastBuffering: \(msText(playerViewModel.lastBufferingElapsedMilliseconds))",
                "engine: \(diagnostics.engineName)", "decodePath: \(diagnostics.decodePath.title)",
                "playbackPipeline: \(diagnostics.playbackPipeline.title)",
                "engineCompact: \(diagnostics.compactDescription)",
                "sourceDynamicRange: \(diagnostics.dynamicRange.rawValue)", "actualCodec: \(diagnostics.codec ?? "-")",
                "actualVideoCodecs: \(diagnostics.videoCodecIdentifier ?? "-")",
                "actualAudioCodecs: \(diagnostics.audioCodecIdentifier ?? "-")",
                "actualResolution: \(diagnostics.resolution ?? "-")",
                "actualFrameRate: \(diagnostics.frameRate ?? "-")",
                "actualBandwidth: \(diagnostics.bandwidth.map(String.init) ?? "-")",
                "actualPresentationSize: \(livePresentationSizeText(playerViewModel.videoPresentationSize))",
                "usesLocalHLSBridge: \(diagnostics.usesLocalHLSBridge ? "true" : "false")",
                "sourceHosts: video=\(diagnostics.sourceVideoHost ?? "-") audio=\(diagnostics.sourceAudioHost ?? "-")",]
        }
        let rotationSnapshot = viewModel.liveRotationSurfaceAlignmentState.snapshot
        let historyState = danmakuStore.isLoadingHistory ? "loading" : (danmakuStore.historyError == nil ? "ready" : "failed")
        lines += ["直播优化:", "  parallelStartup: fixed", "  adaptiveCDN: fixed", "  slowStartupRouteSwitch: fixed",
            "  hlsFastStart: fixed", "  danmakuBatching: fixed", "  rotationSurfaceAlignment: fixed",
            "直播旋转:", "  active: \(rotationSnapshot.isBareSurfaceTransitionActive ? "on" : "off")",
            "  transitions: \(rotationSnapshot.rotationTransitionCount)",
            "  presentationSize: \(rotationSnapshot.presentationSizeText)",
            "  aspectRatio: \(rotationSnapshot.videoAspectRatio.map { String(format: "%.3f", Double($0)) } ?? "-")",
            "  overlayDeferred/flush: \(rotationSnapshot.overlayDeferredCount)/\(rotationSnapshot.overlayFlushCount)",
            "  chatDeferred/flush: \(rotationSnapshot.chatDeferredCount)/\(rotationSnapshot.chatFlushCount)",
            "  lastBareSurface: \(msText(rotationSnapshot.lastBareSurfaceDurationMilliseconds > 0 ? rotationSnapshot.lastBareSurfaceDurationMilliseconds : nil))",
            "直播弹幕:", "  enabled: \(danmakuStore.isEnabled ? "on" : "off")",
            "  connection: \(danmakuStore.connectionPhase.title)", "  chatItems: \(danmakuStore.chatItems.count)",
            "  overlayItems: \(danmakuStore.items.count)", "  history: \(historyState)", ]
        if let connectionError = danmakuStore.connectionError {
            lines.append("  connectionError: \(sanitized(connectionError))")
        }
        if let historyError = danmakuStore.historyError { lines.append("  historyError: \(sanitized(historyError))") }
        if let streamFallbackMessage = viewModel.streamFallbackMessage {
            lines.append("streamFallback: \(sanitized(streamFallbackMessage))")
        }
        lines += ["",
            PlayerPerformanceCopyTextFormatter.performanceCopyText(metricsID: metricsID, session: performanceSession),
            "", "隐私: 不包含播放 URL、签名参数、Cookie 或账号信息。", ]
        return lines.joined(separator: "\n")
    }
    private func sanitized(_ value: String) -> String { value.replacingOccurrences(of: "\n", with: " ") }
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
}

@MainActor private func liveCandidateDiagnosticsSummary(_ candidate: LiveStreamURLCandidate) -> String {
    let health = LiveStreamStartupHealthMemory.shared.snapshot(for: candidate)?.diagnosticsTitle ?? "暂无记录"
    return ["host=\(candidate.url.host ?? "-")", "protocol=\(candidate.protocolName ?? "-")",
        "format=\(candidate.formatName ?? "-")", "codec=\(candidate.codecName ?? "-")", "health=\(health)",
    ].joined(separator: " · ")
}

extension LoadingState {
    fileprivate var liveDiagnosticsTitle: String {
        switch self {
        case .idle: return "空闲"
        case .loading: return "加载中"
        case .loaded: return "已加载"
        case .failed(let message): return "失败：\(message)"
        }
    }
}

nonisolated enum LivePlaybackPolicy {
    static let auxiliaryLoadDelayNanoseconds: UInt64 = 180_000_000
    static let danmakuRenderBatchWindowNanoseconds: UInt64 = 150_000_000
    static let knownUnhealthyHostWatchdogSeconds: TimeInterval = 4.5
    static let slowStartupThresholdMilliseconds = 2_200
    static let slowStartupRouteSwitchDelayMilliseconds = 2_200
    static let stalledFMP4StartupRouteSwitchDelayMilliseconds = 4_500
    static func danmakuRenderBatchWindowNanoseconds(isPowerConstrained: Bool) -> UInt64 {
        isPowerConstrained ? 320_000_000 : danmakuRenderBatchWindowNanoseconds
    }
    static func liveDanmakuClockIntervalNanoseconds(isPlaying: Bool, isPowerConstrained: Bool) -> UInt64 {
        if !isPlaying || isPowerConstrained { return 12_000_000_000 }
        return 6_000_000_000
    }
}

nonisolated struct LiveRotationSurfaceStabilityPolicy: Equatable {
    func hidesContentHost(duringTransitionToLandscape _: Bool) -> Bool { true }
    func allowsContentHostInteraction(duringTransitionToLandscape _: Bool) -> Bool { false }
    func retainsChromeTree() -> Bool { true }
}

nonisolated enum LiveHLSFastStartPolicy {
    static func activatesForDirectLiveHLS(isDirectLiveHLS: Bool, isLiveStream: Bool) -> Bool {
        isDirectLiveHLS && isLiveStream
    }
    static func usesImmediatePlayback(isDirectLiveHLS: Bool, isLiveStream: Bool,
        isStartupFastStartActive: Bool) -> Bool {
        isStartupFastStartActive
            && activatesForDirectLiveHLS(isDirectLiveHLS: isDirectLiveHLS, isLiveStream: isLiveStream)
    }
    static func defersInitialLiveEdgeSeek(streamFormat: String?) -> Bool {
        streamFormat?.localizedCaseInsensitiveContains("ts") == true
    }
}

nonisolated enum LiveStartupAuxiliaryPolicy {
    static func defersUntilFirstFrame(streamFormat: String?) -> Bool {
        streamFormat?.localizedCaseInsensitiveContains("ts") == true
    }
}

nonisolated enum LiveRoomFullscreenMode: Equatable {
    case unavailable, portrait, landscape
}

nonisolated enum LiveRoomVideoDetailLayoutPolicy {
    static let landscapeAspectRatioThreshold: CGFloat = 1.0
    static let portraitAspectRatioThreshold: CGFloat = 0.9
    static func fullscreenMode(videoAspectRatio: CGFloat?) -> LiveRoomFullscreenMode {
        guard let videoAspectRatio, videoAspectRatio.isFinite, videoAspectRatio > 0.1 else { return .unavailable }
        if videoAspectRatio > landscapeAspectRatioThreshold { return .landscape }
        return videoAspectRatio < portraitAspectRatioThreshold ? .portrait : .unavailable
    }
    static func supportsFullscreen(videoAspectRatio: CGFloat?) -> Bool {
        fullscreenMode(videoAspectRatio: videoAspectRatio) != .unavailable
    }
    static func supportsPortraitFullscreen(videoAspectRatio: CGFloat?) -> Bool {
        fullscreenMode(videoAspectRatio: videoAspectRatio) == .portrait
    }
    static func usesLandscapeFullscreen(isLandscape: Bool, videoAspectRatio: CGFloat?) -> Bool {
        isLandscape && fullscreenMode(videoAspectRatio: videoAspectRatio) == .landscape
    }
    static func supportsLandscapeFullscreen(videoAspectRatio: CGFloat?) -> Bool {
        fullscreenMode(videoAspectRatio: videoAspectRatio) == .landscape
    }
    static func adaptiveMode(
        containerSize: CGSize,
        horizontalSizeClass: UserInterfaceSizeClass?,
        isUserLandscapeFullscreen: Bool,
        isPortraitFullscreen: Bool,
        videoAspectRatio: CGFloat?
    ) -> VideoDetailAdaptiveMode {
        if isPortraitFullscreen { return .fullscreen }
        let baseMode = AdaptiveLayoutPolicy.videoDetailMode(
            containerSize: containerSize,
            horizontalSizeClass: horizontalSizeClass,
            isFullscreenActive: false,
            adaptiveEnabled: true
        )
        if baseMode == .twoColumnSplit {
            return isUserLandscapeFullscreen ? .fullscreen : .twoColumnSplit
        }
        let isLandscape = containerSize.width > containerSize.height
        if isUserLandscapeFullscreen || usesLandscapeFullscreen(isLandscape: isLandscape, videoAspectRatio: videoAspectRatio) {
            return .fullscreen
        }
        return .compactStacked
    }
    static func usesTwoColumnSplit(
        containerSize: CGSize,
        horizontalSizeClass: UserInterfaceSizeClass?,
        isUserLandscapeFullscreen: Bool,
        isPortraitFullscreen: Bool,
        videoAspectRatio: CGFloat?
    ) -> Bool {
        adaptiveMode(
            containerSize: containerSize,
            horizontalSizeClass: horizontalSizeClass,
            isUserLandscapeFullscreen: isUserLandscapeFullscreen,
            isPortraitFullscreen: isPortraitFullscreen,
            videoAspectRatio: videoAspectRatio
        ) == .twoColumnSplit
    }
    static func splitPlayerHeight(
        playerColumnWidth: CGFloat,
        containerHeight: CGFloat,
        safeAreaTop: CGFloat
    ) -> CGFloat {
        let effectiveTopSafeArea = max(safeAreaTop, 0)
        let availableStageHeight = max(containerHeight - effectiveTopSafeArea, 220)
        let standard169Height = (max(playerColumnWidth, 1) * 9.0 / 16.0).rounded()
        let maxStageHeight = max(
            min((availableStageHeight * 0.62).rounded(), availableStageHeight - 170),
            min(availableStageHeight, 220)
        )
        return min(availableStageHeight, max(min(standard169Height, maxStageHeight), 220))
    }
}

nonisolated enum LiveRoomPortraitCollapsePolicy {
    static func initialCollapseDelta(
        adaptiveMode: VideoDetailAdaptiveMode,
        videoAspectRatio: CGFloat?,
        maxCollapse: CGFloat,
        defaultStandardAspectEnabled: Bool
    ) -> CGFloat {
        guard adaptiveMode == .compactStacked,
              defaultStandardAspectEnabled,
              maxCollapse > 0.5,
              let videoAspectRatio,
              videoAspectRatio.isFinite,
              videoAspectRatio > 0.1,
              videoAspectRatio < LiveRoomVideoDetailLayoutPolicy.portraitAspectRatioThreshold
        else { return 0 }
        return maxCollapse
    }

    static func shouldCaptureVerticalPan(
        adaptiveMode: VideoDetailAdaptiveMode,
        maxCollapse: CGFloat,
        currentCollapseDelta: CGFloat,
        velocity: CGPoint,
        isTouchInsidePlayerArea: Bool,
        isTouchInsideScrollView: Bool,
        isScrollViewAtTop: Bool
    ) -> Bool {
        guard adaptiveMode == .compactStacked, maxCollapse > 1, !isTouchInsidePlayerArea else { return false }
        guard abs(velocity.y) > abs(velocity.x), abs(velocity.y) > 0.01 else { return false }
        if velocity.y < 0 {
            // Dragging upward outside the player area: consume to shrink player back toward 16:9 before scrolling older danmaku.
            return currentCollapseDelta < maxCollapse - 0.5
        }
        // Dragging downward outside the player area: expand player (when inside chat list, only once already at top).
        return currentCollapseDelta > 0.5 && (!isTouchInsideScrollView || isScrollViewAtTop)
    }
}

nonisolated struct LiveRoomInitialFullscreenPolicy {
    private var hasResolvedInitialMode = false
    mutating func shouldEnterPortraitFullscreen(videoAspectRatio: CGFloat?) -> Bool {
        guard !hasResolvedInitialMode, let videoAspectRatio, videoAspectRatio.isFinite, videoAspectRatio > 0.1 else {
            return false
        }
        hasResolvedInitialMode = true
        return false
    }
}

nonisolated enum LiveRoomSimpleLiveLayoutPolicy {
    static let playerMaximumAspectRatio: CGFloat = 4.0 / 3.0
    static let minimumDetailHeight: CGFloat = 286
    static func playerHeight(
        containerSize: CGSize, safeAreaTop: CGFloat, safeAreaBottom: CGFloat, videoAspectRatio: CGFloat?) -> CGFloat {
        guard containerSize.width > 0, containerSize.height > 0 else { return 0 }
        let aspectRatio = max(videoAspectRatio ?? 16.0 / 9.0, 0.1)
        let preferredHeight = min(containerSize.width / aspectRatio, containerSize.width * playerMaximumAspectRatio)
        let availableHeight = max(
            0, containerSize.height - max(safeAreaTop, 0) - max(safeAreaBottom, 0) - max(minimumDetailHeight, 0))
        return min(preferredHeight, availableHeight).rounded(.down)
    }
}

struct LiveRotationSurfaceAlignmentSnapshot: Equatable {
    var isBareSurfaceTransitionActive = false
    var overlayDeferredCount = 0
    var overlayFlushCount = 0
    var chatDeferredCount = 0
    var chatFlushCount = 0
    var rotationTransitionCount = 0
    var lastBareSurfaceDurationMilliseconds = 0
    var totalBareSurfaceDurationMilliseconds = 0
    var presentationWidth, presentationHeight: Int?
    var videoAspectRatio: CGFloat?
    var lastEvent = "运行中"
    var presentationSizeText: String {
        guard let presentationWidth, let presentationHeight else { return "-" }
        return "\(presentationWidth)x\(presentationHeight)"
    }
}

@MainActor final class LiveRotationSurfaceAlignmentState: ObservableObject {
    @Published private(set) var snapshot = LiveRotationSurfaceAlignmentSnapshot()
    private var bareSurfaceTransitionBeganAt: Date?
    func setBareSurfaceTransitionActive(_ active: Bool) {
        let now = Date()
        update { snapshot in
            guard snapshot.isBareSurfaceTransitionActive != active else { return }
            snapshot.isBareSurfaceTransitionActive = active
            if active {
                bareSurfaceTransitionBeganAt = now
                snapshot.rotationTransitionCount += 1
                snapshot.lastEvent = "旋转中：暂存直播叠层更新"
            } else {
                let elapsed =
                    bareSurfaceTransitionBeganAt.map { max(0, Int((now.timeIntervalSince($0) * 1_000).rounded())) } ?? 0
                bareSurfaceTransitionBeganAt = nil
                if elapsed > 0 {
                    snapshot.lastBareSurfaceDurationMilliseconds = elapsed
                    snapshot.totalBareSurfaceDurationMilliseconds += elapsed
                }
                snapshot.lastEvent = "旋转结束：恢复直播叠层更新"
            }
        }
    }
    func recordOverlayDeferred() { recordEvent("旋转中暂存屏幕弹幕") { $0.overlayDeferredCount += 1 } }
    func recordOverlayFlush() { recordEvent("旋转后合并刷新屏幕弹幕") { $0.overlayFlushCount += 1 } }
    func recordChatDeferred() { recordEvent("旋转中暂存聊天列表") { $0.chatDeferredCount += 1 } }
    func recordChatFlush() { recordEvent("旋转后合并刷新聊天列表") { $0.chatFlushCount += 1 } }
    func updatePresentationSize(_ size: CGSize) {
        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        let isUsable = width > 0 && height > 0
        let aspectRatio = isUsable ? CGFloat(width) / CGFloat(height) : nil
        update { snapshot in
            let nextWidth = isUsable ? width : nil
            let nextHeight = isUsable ? height : nil
            guard snapshot.presentationWidth != nextWidth || snapshot.presentationHeight != nextHeight
                    || snapshot.videoAspectRatio != aspectRatio else { return }
            snapshot.presentationWidth = nextWidth
            snapshot.presentationHeight = nextHeight
            snapshot.videoAspectRatio = aspectRatio
            snapshot.lastEvent = isUsable ? "已更新直播真实画幅" : "等待直播真实画幅"
        }
    }
    private func recordEvent(_ title: String, mutate: (inout LiveRotationSurfaceAlignmentSnapshot) -> Void) {
        update { snapshot in
            mutate(&snapshot)
            snapshot.lastEvent = title
        }
    }
    private func update(_ transform: (inout LiveRotationSurfaceAlignmentSnapshot) -> Void) {
        var next = snapshot
        transform(&next)
        if next != snapshot { snapshot = next }
    }
}

nonisolated struct LiveSlowStartupRouteSwitchPlan: Equatable {
    let primaryIndex, fallbackIndex: Int
    let requiresNoMediaProgress: Bool
    var delayMilliseconds: Int {
        requiresNoMediaProgress ? LivePlaybackPolicy.stalledFMP4StartupRouteSwitchDelayMilliseconds
            : LivePlaybackPolicy.slowStartupRouteSwitchDelayMilliseconds
    }
    func canSwitch(hasReadyItem: Bool, hasBufferedMedia: Bool, hasReceivedBytes: Bool) -> Bool {
        !requiresNoMediaProgress || (!hasReadyItem && !hasBufferedMedia && !hasReceivedBytes)
    }
    static func make(candidates: [LiveStreamURLCandidate], primaryIndex: Int) -> LiveSlowStartupRouteSwitchPlan? {
        guard candidates.indices.contains(primaryIndex) else { return nil }
        let primary = candidates[primaryIndex]
        let isFMP4 = primary.isLikelyHLS && primary.formatName?.lowercased() == "fmp4"
        guard primary.isTransportStreamHLS || isFMP4, let primaryHost = primary.normalizedStartupHost else {
            return nil
        }
        let profile = LiveStreamStartupProfile(primary)
        guard let fallbackIndex = candidates.indices.first(where: { index in
                guard index != primaryIndex, !isFMP4 || index == primaryIndex + 1 else { return false }
                let candidate = candidates[index]
                guard let host = candidate.normalizedStartupHost, host != primaryHost else { return false }
                return candidate.isLikelyHLS && LiveStreamStartupProfile(candidate) == profile
            }) else { return nil }
        return LiveSlowStartupRouteSwitchPlan(
            primaryIndex: primaryIndex, fallbackIndex: fallbackIndex, requiresNoMediaProgress: isFMP4)
    }
}

nonisolated struct LiveStreamStartupHealthSnapshot: Equatable {
    let recentFirstFrameMilliseconds: Int?
    let slowStartCount, failureCount: Int
    var diagnosticsTitle: String {
        var values = [String]()
        if let recentFirstFrameMilliseconds { values.append("最近首帧 \(recentFirstFrameMilliseconds)ms") }
        if slowStartCount > 0 { values.append("慢启动 \(slowStartCount) 次") }
        if failureCount > 0 { values.append("失败 \(failureCount) 次") }
        return values.isEmpty ? "暂无记录" : values.joined(separator: " · ")
    }
}

nonisolated struct LiveStreamStartupProfile: Hashable {
    let source: String
    let protocolName, formatName, codecName: String?
    let quality: Int?
    init(_ candidate: LiveStreamURLCandidate) {
        source = candidate.source
        protocolName = candidate.protocolName
        formatName = candidate.formatName
        codecName = candidate.codecName
        quality = candidate.currentQN
    }
}

@MainActor final class LiveStreamStartupHealthMemory {
    static let shared = LiveStreamStartupHealthMemory()
    private struct RouteKey: Hashable {
        let host: String
        let profile: LiveStreamStartupProfile
    }
    private struct HostHealth {
        var consecutiveFailures, slowStartCount: Int
        var lastFailure: Date
        var lastSlowStart: Date?
        var lastFirstFrameMilliseconds: Int?
    }
    private let healthLifetime: TimeInterval = 10 * 60
    private var healthByRoute = [RouteKey: HostHealth]()
    func orderedStartupCandidates(_ candidates: [LiveStreamURLCandidate]) -> [LiveStreamURLCandidate] {
        guard candidates.count > 1 else { return candidates }
        let now = Date()
        purgeExpiredHealth(now: now)
        let indexed = candidates.enumerated().map { (offset: $0.offset, candidate: $0.element) }
        var ordered = candidates
        for group in Dictionary(grouping: indexed, by: { LiveStreamStartupProfile($0.candidate) }).values
        where group.count > 1 {
            let originalOrder = group.sorted { $0.offset < $1.offset }
            let ranked = originalOrder.sorted { lhs, rhs in
                let lhsRank = healthRank(for: lhs.candidate, now: now)
                let rhsRank = healthRank(for: rhs.candidate, now: now)
                return lhsRank != rhsRank ? lhsRank < rhsRank : lhs.offset < rhs.offset
            }.map(\.candidate)
            for (entry, candidate) in zip(originalOrder, ranked) { ordered[entry.offset] = candidate }
        }
        return ordered
    }
    func recordStartupFailure(for candidate: LiveStreamURLCandidate) {
        guard let key = routeKey(for: candidate) else { return }
        let now = Date()
        purgeExpiredHealth(now: now)
        let existing = healthByRoute[key]
        healthByRoute[key] = HostHealth(consecutiveFailures: min((existing?.consecutiveFailures ?? 0) + 1, 3),
            slowStartCount: existing?.slowStartCount ?? 0, lastFailure: now, lastSlowStart: existing?.lastSlowStart,
            lastFirstFrameMilliseconds: existing?.lastFirstFrameMilliseconds)
    }
    func recordStartupSuccess(for candidate: LiveStreamURLCandidate) {
        guard let key = routeKey(for: candidate), var health = healthByRoute[key] else { return }
        health.consecutiveFailures = 0
        healthByRoute[key] = health.slowStartCount == 0 ? nil : health
    }
    func recordStartupResult(for candidate: LiveStreamURLCandidate, firstFrameMilliseconds: Int) {
        guard firstFrameMilliseconds >= 0, let key = routeKey(for: candidate) else { return }
        let now = Date()
        purgeExpiredHealth(now: now)
        var health = healthByRoute[key]
            ?? HostHealth(consecutiveFailures: 0, slowStartCount: 0, lastFailure: now, lastSlowStart: nil,
                lastFirstFrameMilliseconds: nil)
        health.consecutiveFailures = 0
        health.lastFirstFrameMilliseconds = firstFrameMilliseconds
        if firstFrameMilliseconds >= LivePlaybackPolicy.slowStartupThresholdMilliseconds {
            if health.lastSlowStart.map({ now.timeIntervalSince($0) < 10 }) != true {
                health.slowStartCount = min(health.slowStartCount + 1, 3)
            }
            health.lastSlowStart = now
        } else if health.slowStartCount > 0 {
            health.slowStartCount -= 1
            if health.slowStartCount == 0 { health.lastSlowStart = nil }
        }
        healthByRoute[key] = (health.consecutiveFailures == 0 && health.slowStartCount == 0) ? nil : health
    }
    func snapshot(for candidate: LiveStreamURLCandidate) -> LiveStreamStartupHealthSnapshot? {
        purgeExpiredHealth(now: Date())
        guard let key = routeKey(for: candidate), let health = healthByRoute[key] else { return nil }
        return LiveStreamStartupHealthSnapshot(
            recentFirstFrameMilliseconds: health.lastFirstFrameMilliseconds, slowStartCount: health.slowStartCount,
            failureCount: health.consecutiveFailures)
    }
    func hasRecentFailure(for candidate: LiveStreamURLCandidate) -> Bool {
        purgeExpiredHealth(now: Date())
        guard let key = routeKey(for: candidate), let health = healthByRoute[key] else { return false }
        return health.consecutiveFailures > 0
    }
    func reset() { healthByRoute.removeAll() }
    private func healthRank(for candidate: LiveStreamURLCandidate, now: Date) -> Int {
        guard let key = routeKey(for: candidate), let health = healthByRoute[key],
            now.timeIntervalSince(health.lastFailure) < healthLifetime else { return 0 }
        return health.consecutiveFailures * 10 + health.slowStartCount * 2
    }
    private func routeKey(for candidate: LiveStreamURLCandidate) -> RouteKey? {
        candidate.normalizedStartupHost.map { RouteKey(host: $0, profile: LiveStreamStartupProfile(candidate)) }
    }
    private func purgeExpiredHealth(now: Date) {
        healthByRoute = healthByRoute.filter {
            now.timeIntervalSince($0.value.lastFailure) < healthLifetime
                || $0.value.lastSlowStart.map { now.timeIntervalSince($0) < healthLifetime } == true
        }
    }
}

nonisolated extension LiveStreamURLCandidate {
    fileprivate var normalizedStartupHost: String? {
        url.host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().nilIfEmpty
    }
    fileprivate var isTransportStreamHLS: Bool {
        isLikelyHLS && formatName?.localizedCaseInsensitiveContains("ts") == true
    }
}
