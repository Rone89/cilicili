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
            .onAppear { performanceStore.beginLiveUIObservation() }
            .onDisappear { performanceStore.endLiveUIObservation() }
        } else {
            diagnosticsForm.appNativeSheetSubpageChrome(title: "直播播放诊断") {
                dismiss()
            } trailing: {
                copyButton
            }
            .onAppear { performanceStore.beginLiveUIObservation() }
            .onDisappear { performanceStore.endLiveUIObservation() }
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
    @ObservedObject private var diagnosticsStore: PlayerDiagnosticsStore
    init(playerViewModel: PlayerStateViewModel) {
        self.playerViewModel = playerViewModel
        self._diagnosticsStore = ObservedObject(wrappedValue: playerViewModel.diagnosticsStore)
    }
    var body: some View {
        let diagnostics = diagnosticsStore.engineDiagnostics
        let spec = [diagnostics.codec, diagnostics.resolution, diagnostics.frameRate.map { "\($0) fps" },
            diagnostics.dynamicRange.rawValue.uppercased(), ].compactMap { $0?.nilIfEmpty }.joined(separator: " · ")
        LivePlaybackDiagnosticsRow("阶段", value: playerViewModel.playbackPhase.diagnosticTitle)
        LivePlaybackDiagnosticsRow("首帧", value: msText(diagnosticsStore.firstFrameElapsedMilliseconds), monospaced: true)
        LivePlaybackDiagnosticsRow("Prepare", value: msText(diagnosticsStore.prepareElapsedMilliseconds), monospaced: true)
        LivePlaybackDiagnosticsRow("缓冲", value: "\(diagnosticsStore.bufferingCount) 次", monospaced: true)
        LivePlaybackDiagnosticsRow(
            "最近缓冲", value: msText(diagnosticsStore.lastBufferingElapsedMilliseconds), monospaced: true)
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
    static let auxiliaryFallbackDelayNanoseconds: UInt64 = 2_500_000_000
    static let danmakuRenderBatchWindowNanoseconds: UInt64 = 150_000_000
    static let defaultStartupWatchdogSeconds: TimeInterval = 7.0
    static let knownUnhealthyHostWatchdogSeconds: TimeInterval = 3.5
    static let slowStartupThresholdMilliseconds = 2_000
    static let slowStartupRouteSwitchDelayMilliseconds = 2_000
    static let stalledFMP4StartupRouteSwitchDelayMilliseconds = 2_400
    static let maxSlowStartupRouteSwitches = 2
    static let fastProbeMaxCandidates = 3
    static let fastProbeBudgetNanoseconds: UInt64 = 550_000_000
    static let fastProbeRequestTimeoutSeconds: TimeInterval = 1.2
    static let preloadCacheLifetimeSeconds: TimeInterval = 12.0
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
    static func waitsToMinimizeStallingDuringStartup(
        isDirectLiveHLS: Bool, isLiveStream: Bool, isStartupFastStartActive: Bool, fallback: Bool
    ) -> Bool {
        usesImmediatePlayback(
            isDirectLiveHLS: isDirectLiveHLS, isLiveStream: isLiveStream,
            isStartupFastStartActive: isStartupFastStartActive)
            ? false : fallback
    }
    static func defersInitialLiveEdgeSeek(streamFormat _: String?) -> Bool {
        true
    }
}

nonisolated enum LiveStartupAuxiliaryPolicy {
    static func defersUntilFirstFrame(streamFormat _: String?) -> Bool {
        true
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
    func canSwitch(hasReadyItem: Bool, hasBufferedMedia: Bool, hasReceivedBytes _: Bool) -> Bool {
        // For fMP4 HLS, receiving a tiny .m3u8 manifest alone (bytes > 0) does not prove
        // media segments are flowing; only hold the route once real buffered media exists.
        !requiresNoMediaProgress || !hasBufferedMedia
    }
    static func make(
        candidates: [LiveStreamURLCandidate], primaryIndex: Int, excludedHosts: Set<String> = []
    ) -> LiveSlowStartupRouteSwitchPlan? {
        guard candidates.indices.contains(primaryIndex) else { return nil }
        let primary = candidates[primaryIndex]
        let isFMP4 = primary.isLikelyHLS && primary.formatName?.lowercased() == "fmp4"
        guard primary.isTransportStreamHLS || isFMP4, let primaryHost = primary.normalizedStartupHost else {
            return nil
        }
        let profile = LiveStreamStartupProfile(primary)
        let blockedHosts = excludedHosts.union([primaryHost])
        let searchIndices = Array((primaryIndex + 1)..<candidates.count) + Array(0..<primaryIndex)
        guard let fallbackIndex = searchIndices.first(where: { index in
                let candidate = candidates[index]
                guard let host = candidate.normalizedStartupHost, !blockedHosts.contains(host) else { return false }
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
    var normalizedStartupHost: String? {
        url.host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().nilIfEmpty
    }
    fileprivate var isTransportStreamHLS: Bool {
        isLikelyHLS && formatName?.localizedCaseInsensitiveContains("ts") == true
    }
}

nonisolated struct LiveStreamFastProbeOutcome: Equatable, Sendable {
    let candidates: [LiveStreamURLCandidate]
    let winnerHost: String?
    let probedCount: Int
    let elapsedMilliseconds: Int
    let failedCandidates: [LiveStreamURLCandidate]
    var winnerPlaylist: LiveHLSWarmPlaylist? = nil
}

nonisolated enum LiveStreamCandidateFastProber {
    private enum RaceEvent: Sendable {
        case probeSuccess(index: Int, host: String, finalURL: URL, playlistText: String)
        case probeFailure(index: Int)
        case budgetExpired
    }

    static func candidateIndicesToProbe(
        in candidates: [LiveStreamURLCandidate], maxCount: Int = LivePlaybackPolicy.fastProbeMaxCandidates
    ) -> [Int] {
        guard maxCount > 1,
              let primaryIndex = candidates.firstIndex(where: { $0.isLikelyHLS && $0.normalizedStartupHost != nil })
        else { return [] }
        let primaryProfile = LiveStreamStartupProfile(candidates[primaryIndex])
        var seenHosts = Set<String>()
        var result: [Int] = []
        for index in primaryIndex..<candidates.count {
            let candidate = candidates[index]
            guard candidate.isLikelyHLS,
                  LiveStreamStartupProfile(candidate) == primaryProfile,
                  let host = candidate.normalizedStartupHost,
                  seenHosts.insert(host).inserted
            else { continue }
            result.append(index)
            if result.count >= maxCount { break }
        }
        return result.count >= 2 ? result : []
    }

    static func isValidHLSPlaylistData(_ data: Data) -> Bool {
        guard !data.isEmpty else { return false }
        let prefix = data.prefix(256)
        guard let text = String(data: prefix, encoding: .utf8) ?? String(data: prefix, encoding: .ascii) else {
            return false
        }
        return text.contains("#EXTM3U")
    }

    static func selectFastestCandidates(
        _ candidates: [LiveStreamURLCandidate],
        headers: [String: String],
        session: URLSession,
        budgetNanoseconds: UInt64 = LivePlaybackPolicy.fastProbeBudgetNanoseconds,
        requestTimeout: TimeInterval = LivePlaybackPolicy.fastProbeRequestTimeoutSeconds
    ) async -> LiveStreamFastProbeOutcome {
        let indices = candidateIndicesToProbe(in: candidates)
        guard indices.count >= 2 else {
            return LiveStreamFastProbeOutcome(
                candidates: candidates, winnerHost: nil, probedCount: 0, elapsedMilliseconds: 0, failedCandidates: [])
        }
        let startedAt = CACurrentMediaTime()
        let race = await withTaskGroup(
            of: RaceEvent.self,
            returning: (winnerIndex: Int?, failedIndices: Set<Int>, winnerPlaylist: LiveHLSWarmPlaylist?).self
        ) { group in
            for index in indices {
                let candidate = candidates[index]
                let host = candidate.normalizedStartupHost ?? "-"
                group.addTask(priority: .userInitiated) {
                    var request = URLRequest(url: candidate.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: requestTimeout)
                    request.httpMethod = "GET"
                    request.networkServiceType = .responsiveData
                    for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
                    do {
                        let (data, response) = try await session.data(for: request)
                        guard let http = response as? HTTPURLResponse,
                              (200...299).contains(http.statusCode),
                              isValidHLSPlaylistData(data),
                              let playlistText = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii),
                              playlistText.contains("#EXTM3U")
                        else { return .probeFailure(index: index) }
                        return .probeSuccess(
                            index: index, host: host, finalURL: http.url ?? candidate.url, playlistText: playlistText)
                    } catch {
                        return .probeFailure(index: index)
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: budgetNanoseconds)
                return .budgetExpired
            }

            var failed = Set<Int>()
            var remainingProbes = indices.count
            while let event = await group.next() {
                switch event {
                case .probeSuccess(let index, _, let finalURL, let playlistText):
                    group.cancelAll()
                    let warm = LiveHLSWarmPlaylist(
                        requestedURL: candidates[index].url,
                        finalURL: finalURL,
                        playlistText: playlistText,
                        fetchedAt: CACurrentMediaTime())
                    return (index, failed, warm)
                case .probeFailure(let index):
                    failed.insert(index)
                    remainingProbes -= 1
                    if remainingProbes <= 0 {
                        group.cancelAll()
                        return (nil, failed, nil)
                    }
                case .budgetExpired:
                    group.cancelAll()
                    return (nil, failed, nil)
                }
            }
            return (nil, failed, nil)
        }

        let elapsedMs = max(0, Int(PlayerMetricsLog.elapsedMilliseconds(since: startedAt).rounded()))
        let reordered = reorder(candidates, probedIndices: indices, winnerIndex: race.winnerIndex, failedIndices: race.failedIndices)
        let winnerHost = race.winnerIndex.flatMap { candidates[$0].normalizedStartupHost }
        let failedCandidates = indices.filter { race.failedIndices.contains($0) }.map { candidates[$0] }
        return LiveStreamFastProbeOutcome(
            candidates: reordered, winnerHost: winnerHost, probedCount: indices.count,
            elapsedMilliseconds: elapsedMs, failedCandidates: failedCandidates,
            winnerPlaylist: race.winnerPlaylist)
    }

    static func reorder(
        _ candidates: [LiveStreamURLCandidate],
        probedIndices: [Int],
        winnerIndex: Int?,
        failedIndices: Set<Int>
    ) -> [LiveStreamURLCandidate] {
        guard !probedIndices.isEmpty else { return candidates }
        var ordered = candidates
        var prioritized: [LiveStreamURLCandidate] = []
        if let winnerIndex, probedIndices.contains(winnerIndex) {
            prioritized.append(candidates[winnerIndex])
        }
        for index in probedIndices where index != winnerIndex && !failedIndices.contains(index) {
            prioritized.append(candidates[index])
        }
        for index in probedIndices where index != winnerIndex && failedIndices.contains(index) {
            prioritized.append(candidates[index])
        }
        for (slot, candidate) in zip(probedIndices, prioritized) {
            ordered[slot] = candidate
        }
        return ordered
    }
}

struct PreloadedLiveStreamResult {
    let candidates: [LiveStreamURLCandidate]
    let playableQualities: [LiveStreamQuality]
    let headers: [String: String]
    let probedWinnerHost: String?
    let probedCount: Int
    let probeElapsedMilliseconds: Int
    var warmStartup: LiveHLSWarmStartupPayload? = nil
}

@MainActor final class LiveRoomPreloadCenter {
    static let shared = LiveRoomPreloadCenter()
    private struct Key: Hashable {
        let roomID: Int
        let quality: Int?
    }
    private struct Entry {
        let startedAt: Date
        let task: Task<PreloadedLiveStreamResult, Error>
    }
    private var entries: [Key: Entry] = [:]
    private let maxEntries = 6
    var activeEntryCountForTesting: Int { entries.count }

    func beginPreload(roomID: Int, quality: Int?, api: BiliAPIClient) {
        guard roomID > 0 else { return }
        let now = Date()
        purgeExpired(now: now)
        let key = Key(roomID: roomID, quality: quality)
        if let existing = entries[key], now.timeIntervalSince(existing.startedAt) < LivePlaybackPolicy.preloadCacheLifetimeSeconds {
            return
        }
        let task = makeFetchAndProbeTask(roomID: roomID, quality: quality, api: api)
        entries[key] = Entry(startedAt: now, task: task)
        trimOverflow()
    }

    func claimOrFetch(
        roomID: Int, quality: Int?, api: BiliAPIClient, ignoreCache: Bool = false
    ) async throws -> PreloadedLiveStreamResult {
        let now = Date()
        purgeExpired(now: now)
        let key = Key(roomID: roomID, quality: quality)
        if ignoreCache {
            if let removed = entries.removeValue(forKey: key) {
                discardEntry(removed)
            }
        } else if let entry = entries.removeValue(forKey: key),
                  now.timeIntervalSince(entry.startedAt) < LivePlaybackPolicy.preloadCacheLifetimeSeconds
        {
            do {
                let value = try await entry.task.value
                if !value.candidates.isEmpty { return value }
            } catch {
                // Fall through to a fresh fetch if the preloaded task was cancelled or stale.
                if !Task.isCancelled, !(error is CancellationError), now.timeIntervalSince(entry.startedAt) < 2.5 {
                    throw error
                }
            }
        }
        let task = makeFetchAndProbeTask(roomID: roomID, quality: quality, api: api)
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    func invalidate(roomID: Int) {
        let matchingKeys = entries.keys.filter { $0.roomID == roomID }
        for key in matchingKeys {
            if let removed = entries.removeValue(forKey: key) {
                discardEntry(removed)
            }
        }
    }

    func reset() {
        for entry in entries.values { discardEntry(entry) }
        entries.removeAll()
    }

    nonisolated private static func resolveStreamingSession(for api: BiliAPIClient) -> URLSession {
        let apiSession = api.transportSession()
        let apiProtocols = (apiSession.configuration.protocolClasses ?? []).map { ObjectIdentifier($0) }
        let defaultProtocols = (URLSessionConfiguration.default.protocolClasses ?? []).map { ObjectIdentifier($0) }
        let ephemeralProtocols = (URLSessionConfiguration.ephemeral.protocolClasses ?? []).map { ObjectIdentifier($0) }
        if apiProtocols != defaultProtocols && apiProtocols != ephemeralProtocols {
            return apiSession
        }
        return URLSessionLiveHLSFetcher.shared.underlyingSession
    }

    private func discardEntry(_ entry: Entry) {
        let task = entry.task
        task.cancel()
        Task.detached(priority: .utility) {
            if let result = try? await task.value {
                await result.warmStartup?.prefetchStore.invalidateAll()
            }
        }
    }

    private func makeFetchAndProbeTask(
        roomID: Int, quality: Int?, api: BiliAPIClient
    ) -> Task<PreloadedLiveStreamResult, Error> {
        let streamingSession = Self.resolveStreamingSession(for: api)
        return Task(priority: .userInitiated) { [api, streamingSession] in
            async let streamResultTask = api.fetchLiveStreamInfo(roomID: roomID, quality: quality)
            async let streamHTTPHeadersTask = api.livePlaybackHTTPHeaders(roomID: roomID)
            let (streamResult, headers) = try await (streamResultTask, streamHTTPHeadersTask)
            try Task.checkCancellation()
            let healthOrdered = await MainActor.run {
                LiveStreamStartupHealthMemory.shared.orderedStartupCandidates(streamResult.candidates)
            }
            guard !healthOrdered.isEmpty else {
                return PreloadedLiveStreamResult(
                    candidates: [], playableQualities: streamResult.playableQualities, headers: headers,
                    probedWinnerHost: nil, probedCount: 0, probeElapsedMilliseconds: 0)
            }
            let probeOutcome = await LiveStreamCandidateFastProber.selectFastestCandidates(
                healthOrdered, headers: headers, session: streamingSession)
            try Task.checkCancellation()
            if !probeOutcome.failedCandidates.isEmpty {
                await MainActor.run {
                    for failed in probeOutcome.failedCandidates {
                        LiveStreamStartupHealthMemory.shared.recordStartupFailure(for: failed)
                    }
                }
            }

            var warmStartup: LiveHLSWarmStartupPayload?
            if let winnerPlaylist = probeOutcome.winnerPlaylist,
                let firstCandidate = probeOutcome.candidates.first,
                firstCandidate.url == winnerPlaylist.requestedURL,
                LiveHLSLocalPrefetchPolicy.shouldUsePrefetchProxy(
                    url: firstCandidate.url, isLiveStream: true, isLiveHLS: firstCandidate.isLikelyHLS,
                    formatName: firstCandidate.formatName, environment: .current)
            {
                let prefetchStore = LiveHLSSegmentPrefetchStore()
                let rewritten = LiveHLSManifestRewriter.rewrite(
                    playlistText: winnerPlaylist.playlistText,
                    resolvedPlaylistURL: winnerPlaylist.finalURL,
                    maxPrefetchMediaSegments: LiveHLSLocalPrefetchPolicy.startupPrefetchMediaSegments,
                    registerPlaylist: { $0.absoluteString },
                    registerResource: { url, _ in url.absoluteString })
                if rewritten.isPrefetchableMediaPlaylist && !rewritten.prefetchTargets.isEmpty {
                    let fetcher = URLSessionLiveHLSFetcher(session: streamingSession, ownsSession: false)
                    for target in rewritten.prefetchTargets {
                        if Task.isCancelled {
                            await prefetchStore.invalidateAll()
                            throw CancellationError()
                        }
                        let targetURL = target.url
                        let isInit = target.isInit
                        await prefetchStore.schedulePrefetch(url: targetURL, isInit: isInit) {
                            let res = try await fetcher.fetch(
                                url: targetURL, headers: headers,
                                timeout: LiveHLSLocalPrefetchPolicy.startupSegmentTimeoutSeconds)
                            guard (200...299).contains(res.statusCode), !res.data.isEmpty else {
                                throw URLError(.badServerResponse)
                            }
                            return (
                                res.data,
                                LiveHLSLocalPrefetchProxy.resolvedSegmentContentType(
                                    url: targetURL, headerType: res.contentType)
                            )
                        }
                    }
                }
                if Task.isCancelled {
                    await prefetchStore.invalidateAll()
                    throw CancellationError()
                }
                warmStartup = LiveHLSWarmStartupPayload(playlist: winnerPlaylist, prefetchStore: prefetchStore)
            }

            return PreloadedLiveStreamResult(
                candidates: probeOutcome.candidates,
                playableQualities: streamResult.playableQualities,
                headers: headers,
                probedWinnerHost: probeOutcome.winnerHost,
                probedCount: probeOutcome.probedCount,
                probeElapsedMilliseconds: probeOutcome.elapsedMilliseconds,
                warmStartup: warmStartup)
        }
    }

    private func purgeExpired(now: Date) {
        let expiredKeys = entries.compactMap { key, entry in
            now.timeIntervalSince(entry.startedAt) >= LivePlaybackPolicy.preloadCacheLifetimeSeconds ? key : nil
        }
        for key in expiredKeys {
            if let removed = entries.removeValue(forKey: key) {
                discardEntry(removed)
            }
        }
    }

    private func trimOverflow() {
        guard entries.count > maxEntries else { return }
        let sortedKeys = entries.sorted { $0.value.startedAt < $1.value.startedAt }.map(\.key)
        for key in sortedKeys.prefix(entries.count - maxEntries) {
            if let removed = entries.removeValue(forKey: key) {
                discardEntry(removed)
            }
        }
    }
}
