import Combine
import Foundation
import SwiftUI
import UIKit

struct VideoDetailNetworkDiagnosticsButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label("网络诊断", systemImage: "waveform.path.ecg.rectangle").font(.caption.weight(.semibold)).frame(
                maxWidth: .infinity)
        }.buttonStyle(.bordered).controlSize(.regular).accessibilityLabel("打开网络诊断")
    }
}

struct VideoDetailNetworkDiagnosticsRenderSnapshot: Equatable {
    var videoTitle = ""
    var metricsID = ""
    var selectedPlayVariant: PlayVariant?
    var playerViewModel: PlayerStateViewModel?
    var detailLoadElapsedMilliseconds, playURLElapsedMilliseconds, relatedElapsedMilliseconds: Int?
    var lastPlayURLSource: String?
    var resumeDiagnostics = PlaybackResumeDiagnostics.none
    var playbackFallbackMessage: String?
    init() {}
    init(viewModel: VideoDetailViewModel) {
        videoTitle = viewModel.detail.title
        metricsID = viewModel.detail.bvid
        selectedPlayVariant = viewModel.selectedPlayVariant
        playerViewModel = viewModel.stablePlayerViewModel
        detailLoadElapsedMilliseconds = viewModel.detailLoadElapsedMilliseconds
        playURLElapsedMilliseconds = viewModel.playURLElapsedMilliseconds
        relatedElapsedMilliseconds = viewModel.relatedElapsedMilliseconds
        lastPlayURLSource = viewModel.lastPlayURLSource
        resumeDiagnostics = viewModel.resumeDiagnostics
        playbackFallbackMessage = viewModel.playbackFallbackMessage
    }
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.videoTitle == rhs.videoTitle && lhs.metricsID == rhs.metricsID
            && lhs.selectedPlayVariant == rhs.selectedPlayVariant && lhs.playerViewModel === rhs.playerViewModel
            && lhs.detailLoadElapsedMilliseconds == rhs.detailLoadElapsedMilliseconds
            && lhs.playURLElapsedMilliseconds == rhs.playURLElapsedMilliseconds
            && lhs.relatedElapsedMilliseconds == rhs.relatedElapsedMilliseconds
            && lhs.lastPlayURLSource == rhs.lastPlayURLSource && lhs.resumeDiagnostics == rhs.resumeDiagnostics
            && lhs.playbackFallbackMessage == rhs.playbackFallbackMessage
    }
}

@MainActor final class VideoDetailNetworkDiagnosticsRenderStore: ObservableObject {
    @Published private var snapshot = VideoDetailNetworkDiagnosticsRenderSnapshot()
    var videoTitle: String { snapshot.videoTitle }
    var metricsID: String { snapshot.metricsID }
    var selectedPlayVariant: PlayVariant? { snapshot.selectedPlayVariant }
    var playerViewModel: PlayerStateViewModel? { snapshot.playerViewModel }
    var detailLoadElapsedMilliseconds: Int? { snapshot.detailLoadElapsedMilliseconds }
    var playURLElapsedMilliseconds: Int? { snapshot.playURLElapsedMilliseconds }
    var relatedElapsedMilliseconds: Int? { snapshot.relatedElapsedMilliseconds }
    var lastPlayURLSource: String? { snapshot.lastPlayURLSource }
    var resumeDiagnostics: PlaybackResumeDiagnostics { snapshot.resumeDiagnostics }
    var playbackFallbackMessage: String? { snapshot.playbackFallbackMessage }
    func update(_ next: VideoDetailNetworkDiagnosticsRenderSnapshot) { if next != snapshot { snapshot = next } }
}

enum PlaybackNetworkDiagnosticFormat {
    private static let sourceTitles: [String: String] = [
        "playableCache": "可播放缓存", "playableCachePreferredMiss": "可播放缓存，画质待刷新",
        "playableCacheTargetMiss": "可播放缓存，目标画质待刷新", "playableCacheStaleWhileRefresh": "可播放缓存，后台刷新", "cache": "缓存",
        "cachePreferredMiss": "缓存，画质待刷新", "cacheTargetMiss": "缓存，目标画质待刷新", "pendingCache": "预加载结果",
        "pendingCachePreferredMiss": "预加载结果，画质待刷新", "pendingCacheTargetMiss": "预加载结果，目标画质待刷新",
        "pendingCacheStaleWhileRefresh": "预加载结果，后台刷新", "detailWarmCache": "详情预热缓存", "network": "网络请求",
        "playableCacheFallbackAfterNetworkFailure": "可播放缓存降级", "cacheFallbackAfterNetworkFailure": "缓存降级",
        "pendingCacheFallbackAfterNetworkFailure": "预加载缓存降级", "stalePlayableCacheAfterNetworkFailure": "过期可播放缓存降级",
        "memoryPlayableCacheAfterNetworkFailure": "内存可播放缓存降级", "startupRecovery": "启动取流恢复", "networkRecovery": "完整取流恢复",
        "networkOrCache": "网络/缓存",
    ]
    private static let stateTitles: [String: String] = [
        "hit": "命中", "pending": "等待中", "miss": "未命中", "uncached": "未缓存", "skippedPending": "已有任务", "ready": "已就绪",
        "skip": "跳过", "skipped": "跳过",
    ]
    static func formattedMilliseconds(_ value: Int?) -> String {
        guard let value else { return "未记录" }
        return value >= 1000 ? String(format: "%.2f s", Double(value) / 1000) : "\(value) ms"
    }
    static func formattedBytes(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
    static func hlsVariantText(_ diagnostics: PlayerEngineDiagnostics) -> String {
        let count = diagnostics.hlsVideoVariantCount
        let qualities = diagnostics.hlsVideoVariantQualities.map { "q\($0)" }.joined(separator: "/")
        return qualities.isEmpty ? "\(count) 档" : "\(count) 档 · \(qualities)"
    }
    static func streamModeTitle(for variant: PlayVariant?) -> String {
        guard let variant else { return "未获取" }
        if variant.videoStream != nil || variant.audioStream != nil {
            return variant.audioURL == nil ? "DASH 视频流" : "DASH 音视频分离"
        }
        return "Progressive 单流"
    }
    static func frameRateTitle(for variant: PlayVariant?) -> String {
        guard let frameRate = nilIfEmpty(variant?.frameRate) else { return "未知" }
        return frameRate.localizedCaseInsensitiveContains("fps") ? frameRate : "\(frameRate) fps"
    }
    static func bandwidthTitle(for variant: PlayVariant?) -> String {
        guard let bandwidth = variant?.bandwidth, bandwidth > 0 else { return "未知" }
        return String(format: "%.2f Mbps", Double(bandwidth) / 1_000_000)
    }
    static func formattedResumeTime(_ time: TimeInterval?) -> String {
        guard let time, time.isFinite, time > 0 else { return "无" }
        return "\(BiliFormatters.duration(Int(time.rounded()))) · \(String(format: "%.1fs", time))"
    }
    static func nilIfEmpty(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
    static func playURLSourceTitle(_ source: String?) -> String {
        guard let source else { return "未获取" }
        return sourceTitles[source] ?? source
    }
    static func playbackURLPreferenceSummary(_ snapshot: PlaybackURLPreferenceSnapshot) -> String {
        "\(snapshot.networkTitle) · \(playbackURLThroughputText(snapshot.averageKilobytesPerSecond)) · 失败 \(snapshot.failureRatePercent)% · \(snapshot.attemptCount) 样本 · \(snapshot.lastUpdatedAt.formatted(date: .abbreviated, time: .shortened))"
    }
    static func hlsBridgeSourceSummary(_ snapshot: HLSBridgeSourceDiagnosticsSnapshot) -> String {
        var parts = [
            playbackURLThroughputText(snapshot.averageKilobytesPerSecond), "失败 \(snapshot.failureRatePercent)%",
            "\(snapshot.attemptCount) 样本",
        ]
        if snapshot.isSessionAvoided {
            parts.append(
                "避让 \(snapshot.avoidanceReason ?? "-") 至 \(snapshot.avoidanceExpiresAt.map { $0.formatted(date: .omitted, time: .shortened) } ?? "-")"
            )
        }
        return parts.joined(separator: " · ")
    }
    static func playbackURLThroughputText(_ kilobytesPerSecond: Int) -> String {
        guard kilobytesPerSecond > 0 else { return "吞吐 -" }
        return kilobytesPerSecond >= 1024
            ? String(format: "%.1f MB/s", Double(kilobytesPerSecond) / 1024) : "\(kilobytesPerSecond) KB/s"
    }
    static func startupPlayURLTitle(for session: PlayerPerformanceSession) -> String {
        var parts = [playURLSourceTitle(session.startupPlayURLSource ?? session.startupSource)]
        if let count = session.startupPlayURLVariantCount { parts.append("\(count) 档") }
        return parts.joined(separator: " · ")
    }
    static func startupQualityTitle(_ quality: Int?) -> String {
        quality.map { "\(LibraryStore.videoQualityTitle($0)) · q\($0)" } ?? "未记录"
    }
    static func startupRoutePlanTitle(for session: PlayerPerformanceSession) -> String {
        formattedStartupState(session.startupRoutePlanState, milliseconds: session.startupRoutePlanMilliseconds)
    }
    static func startupRoutePrebuildTitle(for session: PlayerPerformanceSession) -> String {
        formattedStartupState(session.startupRoutePrebuildState, milliseconds: session.startupRoutePrebuildMilliseconds)
    }
    static func startupPackageTitle(for session: PlayerPerformanceSession) -> String {
        let parts = [
            session.startupPackageRoutePlanState.map { "Route \(startupStateTitle($0))" },
            session.startupPackageRangeState.map { "Range \(startupStateTitle($0))" },
        ].compactMap { $0 }
        return parts.isEmpty ? "未记录" : parts.joined(separator: " · ")
    }
    static func startupRangeWarmTitle(for session: PlayerPerformanceSession) -> String {
        if let state = session.startupRangeWarmState {
            return formattedStartupState(state, milliseconds: session.startupRangeWarmMilliseconds)
        }
        return formattedStartupState(session.startupPackageRangeState, milliseconds: nil)
    }
    static func formattedStartupState(_ state: String?, milliseconds: Int?) -> String {
        guard let state else { return "未记录" }
        let title = startupStateTitle(state)
        return milliseconds.map { "\(title) · \(formattedMilliseconds($0))" } ?? title
    }
    static func startupStateTitle(_ state: String) -> String { stateTitles[state] ?? state }
}

enum PlaybackNetworkPlayerDiagnosticSnapshot {
    @MainActor static func playerStateTitle(_ playerViewModel: PlayerStateViewModel) -> String {
        if let msg = playerViewModel.errorMessage, !msg.isEmpty { return "播放错误" }
        if playerViewModel.isPreparing { return "准备中" }
        if playerViewModel.isBuffering { return "缓冲中" }
        return playerViewModel.isPlaying ? "播放中" : "暂停/待播"
    }
    nonisolated static func hardwareCompatibilityTitle(_ value: Bool?) -> String {
        value.map { $0 ? "是" : "否" } ?? "未知"
    }
    @MainActor static func rows(playerViewModel: PlayerStateViewModel) -> [(String, String)] {
        let d = playerViewModel.engineDiagnostics
        let progress = Int((min(max(playerViewModel.loadingProgress, 0), 1) * 100).rounded())
        var result: [(String, String)] = [
            ("状态", playerStateTitle(playerViewModel)), ("阶段", playerViewModel.playbackPhase.diagnosticTitle),
            ("引擎", d.engineName), ("解码", d.decodePath.title), ("实际编码", d.codec ?? "未知"),
            ("请求硬解", d.hardwareDecodeRequested ? "是" : "否"),
            ("硬解兼容", hardwareCompatibilityTitle(d.isHardwareDecodeCompatible)),
            ("异步硬解", d.asynchronousDecompressionEnabled ? "开启" : "关闭"),
        ]
        if d.hlsVideoVariantCount > 0 { result.append(("HLS 档位", PlaybackNetworkDiagnosticFormat.hlsVariantText(d))) }
        result += [
            ("首帧", playerViewModel.hasPresentedPlayback ? "已显示" : "等待中"),
            ("缓冲", playerViewModel.isBuffering ? "缓冲中" : "未缓冲"), ("可拖动", playerViewModel.canSeek ? "可用" : "等待就绪"),
            ("恢复次数", "\(playerViewModel.recoveryAttemptCount)"),
            ("准备耗时", PlaybackNetworkDiagnosticFormat.formattedMilliseconds(playerViewModel.prepareElapsedMilliseconds)),
            (
                "首帧耗时",
                PlaybackNetworkDiagnosticFormat.formattedMilliseconds(playerViewModel.firstFrameElapsedMilliseconds)
            ), ("缓冲次数", "\(playerViewModel.bufferingCount)"),
            (
                "最近缓冲",
                PlaybackNetworkDiagnosticFormat.formattedMilliseconds(playerViewModel.lastBufferingElapsedMilliseconds)
            ), ("加载进度", "\(progress)%"),
        ]
        if let fb = d.preferredForwardBufferDuration { result.append(("前向缓冲", String(format: "%.2fs", fb))) }
        return result
    }
}

extension PlaybackEnvironment.NetworkClass {
    var diagnosticTitle: String {
        switch self {
        case .wifi: "Wi-Fi"
        case .cellular: "蜂窝网络"
        case .constrained: "受限网络"
        case .unknown: "未知"
        }
    }
}

private func diagnosticRow(_ title: String, _ value: String) -> some View {
    LabeledContent {
        Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
    } label: {
        Text(title)
    }
}

private func diagnosticMultilineRow(_ title: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 12) {
        Text(title).font(.subheadline)
        Text(value).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
    }.frame(maxWidth: .infinity, alignment: .leading)
}

@ViewBuilder private func optionalMultilineRow(_ title: String, _ value: String?) -> some View {
    if let value { diagnosticMultilineRow(title, value) }
}

private struct ObservedNetworkPlayerSection: View {
    @ObservedObject var playerViewModel: PlayerStateViewModel
    @ObservedObject private var diagnosticsStore: PlayerDiagnosticsStore
    @ObservedObject private var loadingProgressStore: PlayerLoadingProgressStore
    let fallbackMessage: String?
    init(playerViewModel: PlayerStateViewModel, fallbackMessage: String?) {
        self.playerViewModel = playerViewModel
        self._diagnosticsStore = ObservedObject(wrappedValue: playerViewModel.diagnosticsStore)
        self._loadingProgressStore = ObservedObject(wrappedValue: playerViewModel.loadingProgressStore)
        self.fallbackMessage = fallbackMessage
    }
    var body: some View {
        Section("播放器") {
            ForEach(PlaybackNetworkPlayerDiagnosticSnapshot.rows(playerViewModel: playerViewModel), id: \.0) {
                diagnosticRow($0.0, $0.1)
            }
            if let error = playerViewModel.errorMessage, !error.isEmpty { diagnosticMultilineRow("错误", error) }
            if let fb = fallbackMessage, !fb.isEmpty { diagnosticMultilineRow("降级信息", fb) }
        }
    }
}

nonisolated enum PlaybackNetworkDiagnosticsPresentationPolicy {
    static let showsStickyTrailingCopyButton = true

    static func copyButtonTitle(isCopied: Bool) -> String {
        isCopied ? "已复制" : "复制"
    }

    static func copyRowTitle(isCopied: Bool) -> String {
        isCopied ? "已复制诊断信息" : "复制诊断信息"
    }
}

struct PlaybackNetworkDiagnosticsSheet: View {
    @ObservedObject var diagnosticsStore: VideoDetailNetworkDiagnosticsRenderStore
    @ObservedObject var relatedStore: VideoDetailRelatedRenderStore
    @ObservedObject var libraryStore: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.videoDetailSplitSheetDismiss) private var splitSheetDismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @StateObject private var performanceObserver: PlayerPerformanceSessionObserver
    @State private var isProbingPlaybackCDN = false
    @State private var playbackCDNProbeTask: Task<Void, Never>?
    @State private var copiedMessageTask: Task<Void, Never>?
    @State private var playbackCDNProbeToken: UUID?
    @State private var copiedMessageToken: UUID?
    @State private var probeMessage: String?
    @State private var copiedMessage: String?
    @State private var cacheSummary: ResourceCacheSummary?
    @State private var playbackURLPreferenceSnapshots: [PlaybackURLPreferenceSnapshot] = []
    @State private var hlsBridgeSourceSnapshots: [HLSBridgeSourceDiagnosticsSnapshot] = []
    init(
        diagnosticsStore: VideoDetailNetworkDiagnosticsRenderStore, relatedStore: VideoDetailRelatedRenderStore,
        libraryStore: LibraryStore
    ) {
        self.diagnosticsStore = diagnosticsStore
        self.relatedStore = relatedStore
        self.libraryStore = libraryStore
        _performanceObserver = StateObject(
            wrappedValue: PlayerPerformanceSessionObserver(metricsID: diagnosticsStore.metricsID))
    }
    private var variant: PlayVariant? { diagnosticsStore.selectedPlayVariant }
    private var currentHostSnapshot: PlaybackURLPreferenceSnapshot? {
        guard let host = variant?.videoURL?.host?.lowercased() else { return nil }
        return playbackURLPreferenceSnapshots.first { $0.host == host }
            ?? PlaybackURLPreferenceStore.shared.snapshot(forHost: host)
    }
    var body: some View {
        let env = PlaybackEnvironment.current
        let refreshTaskID = "\(diagnosticsStore.metricsID)|\(variant?.id ?? "none")"
        NavigationStack {
            Form {
                Section {
                    let isCopied = copiedMessage != nil
                    Button(action: copyDiagnostics) {
                        Label(
                            PlaybackNetworkDiagnosticsPresentationPolicy.copyRowTitle(isCopied: isCopied),
                            systemImage: isCopied ? "checkmark.circle.fill" : "doc.on.doc")
                    }
                    .tint(isCopied ? .green : appTintColor)
                    Button(action: probePlaybackCDN) {
                        HStack(spacing: 8) {
                            Label(isProbingPlaybackCDN ? "CDN 测速中" : "重新测速 CDN", systemImage: "speedometer")
                            Spacer(minLength: 8)
                            if isProbingPlaybackCDN {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .tint(appTintColor)
                    .disabled(isProbingPlaybackCDN)
                    if let probeMessage { Text(probeMessage).font(.caption).foregroundStyle(.secondary) }
                }
                cdnSection
                hlsBridgeSection
                loadingMetricsSection
                resumeSection
                streamSection
                playerStatusSection
                baselineSection
                Section("设备网络") {
                    diagnosticRow("网络类型", env.networkClass.diagnosticTitle)
                    diagnosticRow("省电模式", env.isLowPowerModeEnabled ? "开启" : "关闭")
                    diagnosticRow("温控限制", env.isThermallyConstrained ? "已触发" : "未触发")
                    diagnosticRow("保守播放策略", env.shouldPreferConservativePlayback ? "启用" : "未启用")
                }
                probeSection
            }.appNativeSheetRootChrome(title: "网络诊断") {
                if let splitSheetDismiss { splitSheetDismiss() } else { dismiss() }
            } trailing: {
                if PlaybackNetworkDiagnosticsPresentationPolicy.showsStickyTrailingCopyButton {
                    let isCopied = copiedMessage != nil
                    Button(action: copyDiagnostics) {
                        Label(
                            PlaybackNetworkDiagnosticsPresentationPolicy.copyButtonTitle(isCopied: isCopied),
                            systemImage: isCopied ? "checkmark" : "doc.on.doc")
                    }
                    .tint(isCopied ? .green : appTintColor)
                    .accessibilityLabel(
                        PlaybackNetworkDiagnosticsPresentationPolicy.copyRowTitle(isCopied: isCopied))
                }
            }.task {
                playbackURLPreferenceSnapshots = PlaybackURLPreferenceStore.shared.rankedSnapshots(limit: 8)
                await refreshHLSBridgeSources()
                cacheSummary = await ResourceCacheCenter.summary()
            }.task(id: refreshTaskID) { await refreshHLSBridgeSources() }.onChange(of: diagnosticsStore.metricsID) {
                _, id in performanceObserver.updateContext(metricsID: id)
            }
        }.onDisappear {
            cancelPlaybackCDNProbe()
            copiedMessageTask?.cancel()
            copiedMessageTask = nil
            copiedMessageToken = nil
        }.onChange(of: diagnosticsStore.metricsID) { _, _ in cancelPlaybackCDNProbe() }
    }
    private var cdnSection: some View {
        Section("CDN") {
            diagnosticRow("当前使用", libraryStore.effectivePlaybackCDNPreference.title)
            diagnosticRow("设置模式", libraryStore.playbackCDNPreference.title)
            diagnosticRow("网络协议", libraryStore.playbackNetworkAddressFamilyPreference.title)
            if libraryStore.playbackCDNPreference == .automatic {
                diagnosticRow("测速参考", libraryStore.automaticPlaybackCDNRecommendation?.title ?? "暂无可用推荐")
                if let avoidance = libraryStore.activePlaybackCDNAvoidanceDescription {
                    diagnosticRow("临时避让", avoidance)
                }
            }
            diagnosticRow("视频 Host", variant?.videoURL?.host ?? "未获取")
            if let audioURL = variant?.audioURL { diagnosticRow("音频 Host", audioURL.host ?? "未知") }
            if let currentHostSnapshot {
                diagnosticMultilineRow(
                    "当前 Host 历史", PlaybackNetworkDiagnosticFormat.playbackURLPreferenceSummary(currentHostSnapshot))
            }
            if !playbackURLPreferenceSnapshots.isEmpty {
                DisclosureGroup {
                    ForEach(playbackURLPreferenceSnapshots.prefix(6)) { snap in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(snap.host).font(.caption.monospaced()).lineLimit(1)
                                Spacer(minLength: 8)
                                Text("\(snap.averageMilliseconds) ms").font(.caption.monospacedDigit()).foregroundStyle(
                                    .secondary)
                            }
                            Text(PlaybackNetworkDiagnosticFormat.playbackURLPreferenceSummary(snap)).font(.caption2)
                                .foregroundStyle(snap.failureCount > 0 ? .orange : .secondary).lineLimit(2)
                        }.padding(.vertical, 3)
                    }
                } label: {
                    Label("真实播放排行", systemImage: "list.bullet.rectangle")
                }
            }
        }
    }
    @ViewBuilder private var hlsBridgeSection: some View {
        if variant?.audioURL != nil {
            Section("HLSBridge") {
                if hlsBridgeSourceSnapshots.isEmpty {
                    Text("等待 HLSBridge 线路样本").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(hlsBridgeSourceSnapshots.prefix(8)) { snap in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text("#\(snap.order)").font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
                                Text(snap.host).font(.caption.monospaced()).lineLimit(1)
                                Spacer(minLength: 8)
                                if snap.isSessionAvoided { Text("避让").font(.caption2).foregroundStyle(.orange) }
                                Text(snap.averageMilliseconds.map { "\($0) ms" } ?? "-").font(
                                    .caption.monospacedDigit()
                                ).foregroundStyle(.secondary)
                            }
                            Text(PlaybackNetworkDiagnosticFormat.hlsBridgeSourceSummary(snap)).font(.caption2)
                                .foregroundStyle(snap.isSessionAvoided || snap.failureCount > 0 ? .orange : .secondary)
                                .lineLimit(2)
                        }.padding(.vertical, 3)
                    }
                }
            }
        }
    }
    private var loadingMetricsSection: some View {
        Section("加载耗时") {
            diagnosticRow(
                "视频详情",
                PlaybackNetworkDiagnosticFormat.formattedMilliseconds(diagnosticsStore.detailLoadElapsedMilliseconds))
            diagnosticRow(
                "播放地址",
                PlaybackNetworkDiagnosticFormat.formattedMilliseconds(diagnosticsStore.playURLElapsedMilliseconds))
            diagnosticRow(
                "相关推荐",
                PlaybackNetworkDiagnosticFormat.formattedMilliseconds(diagnosticsStore.relatedElapsedMilliseconds))
            diagnosticRow(
                "取流来源", PlaybackNetworkDiagnosticFormat.playURLSourceTitle(diagnosticsStore.lastPlayURLSource))
            if relatedStore.lastLoadTimedOut {
                Label("相关推荐最近一次加载超时，已停止等待并保留主播放优先。", systemImage: "clock.badge.exclamationmark").font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }
    private var resumeSection: some View {
        let diag = diagnosticsStore.resumeDiagnostics
        return Section("续播") {
            diagnosticRow("来源", diag.sourceTitle)
            diagnosticRow("目标", PlaybackNetworkDiagnosticFormat.formattedResumeTime(diag.targetTime))
            diagnosticRow("CID", diag.cid.map(String.init) ?? "未确定")
            diagnosticRow("状态", diag.statusTitle)
            if let currentTime = diag.currentTime {
                diagnosticRow("当前位置", PlaybackNetworkDiagnosticFormat.formattedResumeTime(currentTime))
            }
            diagnosticMultilineRow("决策原因", diag.reason)
        }
    }
    private var streamSection: some View {
        Section("当前流") {
            diagnosticRow("清晰度", variant?.title ?? "未选择")
            diagnosticRow("封装模式", PlaybackNetworkDiagnosticFormat.streamModeTitle(for: variant))
            diagnosticRow("编码", PlaybackNetworkDiagnosticFormat.nilIfEmpty(variant?.codec) ?? "未知")
            diagnosticRow("分辨率", PlaybackNetworkDiagnosticFormat.nilIfEmpty(variant?.resolution) ?? "未知")
            diagnosticRow("帧率", PlaybackNetworkDiagnosticFormat.frameRateTitle(for: variant))
            diagnosticRow("带宽", PlaybackNetworkDiagnosticFormat.bandwidthTitle(for: variant))
            if let subtitle = PlaybackNetworkDiagnosticFormat.nilIfEmpty(variant?.subtitle) {
                diagnosticMultilineRow("档位信息", subtitle)
            }
        }
    }
    @ViewBuilder private var playerStatusSection: some View {
        if let playerViewModel = diagnosticsStore.playerViewModel {
            ObservedNetworkPlayerSection(
                playerViewModel: playerViewModel, fallbackMessage: diagnosticsStore.playbackFallbackMessage)
        } else {
            Section("播放器") {
                diagnosticRow("状态", "等待播放器")
                diagnosticRow("阶段", "等待播放器")
                if let msg = diagnosticsStore.playbackFallbackMessage, !msg.isEmpty {
                    diagnosticMultilineRow("降级信息", msg)
                }
            }
        }
    }
    private var baselineSection: some View {
        Section("性能基线") {
            if let session = performanceObserver.session {
                diagnosticRow(
                    "总首帧", PlaybackNetworkDiagnosticFormat.formattedMilliseconds(session.firstFrameTotalMilliseconds))
                diagnosticRow(
                    "播放器首帧", PlaybackNetworkDiagnosticFormat.formattedMilliseconds(session.firstFramePlayerMilliseconds)
                )
                diagnosticRow(
                    "取流耗时", PlaybackNetworkDiagnosticFormat.formattedMilliseconds(session.playURLMilliseconds))
                diagnosticRow("取流来源", PlaybackNetworkDiagnosticFormat.startupPlayURLTitle(for: session))
                diagnosticRow(
                    "Prepare", PlaybackNetworkDiagnosticFormat.formattedMilliseconds(session.prepareMilliseconds))
                diagnosticRow("启动档位", PlaybackNetworkDiagnosticFormat.startupQualityTitle(session.startupQuality))
                diagnosticRow("目标档位", PlaybackNetworkDiagnosticFormat.startupQualityTitle(session.startupTargetQuality))
                diagnosticRow("HLS Route", PlaybackNetworkDiagnosticFormat.startupRoutePlanTitle(for: session))
                if session.startupRoutePrebuildState != nil {
                    diagnosticRow("Route 预构建", PlaybackNetworkDiagnosticFormat.startupRoutePrebuildTitle(for: session))
                }
                diagnosticRow("启动包", PlaybackNetworkDiagnosticFormat.startupPackageTitle(for: session))
                diagnosticRow("首片预热", PlaybackNetworkDiagnosticFormat.startupRangeWarmTitle(for: session))
                optionalMultilineRow("播放反馈", session.networkMessage)
                optionalMultilineRow("首帧分段", session.startupBreakdownMessage)
                optionalMultilineRow("HLS 启动请求", session.hlsStartupMessage)
                optionalMultilineRow("启动决策", session.startupDecisionMessage)
                optionalMultilineRow("AccessLog", session.accessLogMessage)
                optionalMultilineRow("播放恢复", session.playbackRecoveryMessage)
                if let ms = session.resumeApplyMilliseconds {
                    diagnosticRow("续播 Seek", PlaybackNetworkDiagnosticFormat.formattedMilliseconds(ms))
                }
                if session.resumeRecoveryCount > 0 {
                    diagnosticRow("续播验证", "\(session.resumeRecoveryCount) 次，慢 \(session.resumeRecoverySlowCount) 次")
                }
                if let ms = session.lastResumeRecoveryMilliseconds {
                    diagnosticRow("续播落点", PlaybackNetworkDiagnosticFormat.formattedMilliseconds(ms))
                }
                diagnosticRow("缓冲次数", "\(session.bufferCount)")
                diagnosticRow("Seek 次数", "\(session.seekCount)")
                if session.seekRecoveryCount > 0 { diagnosticRow("Seek 恢复", "\(session.seekRecoveryCount) 次") }
                if session.speedBoostCount > 0 {
                    diagnosticRow("长按倍速", "\(session.speedBoostCount) 次，中断 \(session.speedBoostInterruptionCount) 次")
                }
                optionalMultilineRow("最近 Seek", session.seekMessage)
                optionalMultilineRow("最近续播验证", session.resumeRecoveryMessage)
                optionalMultilineRow("最近恢复", session.seekRecoveryMessage)
                optionalMultilineRow("首帧调度", session.startupSchedulerMessage)
                optionalMultilineRow("最近倍速", session.speedBoostMessage)
                optionalMultilineRow("质量补充", session.qualitySupplementMessage)
                if !session.timeline.isEmpty {
                    diagnosticMultilineRow(
                        "播放时间线", session.timeline.suffix(8).map(\.compactDescription).joined(separator: "\n"))
                }
            } else {
                Text("等待播放性能事件").font(.caption).foregroundStyle(.secondary)
            }
            if let cacheSummary {
                diagnosticRow(
                    "API SWR 缓存",
                    "\(cacheSummary.apiMemory.count) 条 · \(PlaybackNetworkDiagnosticFormat.formattedBytes(cacheSummary.apiMemory.estimatedBytes))"
                )
                diagnosticRow(
                    "API 命中",
                    "fresh \(cacheSummary.apiMemory.hits) · stale \(cacheSummary.apiMemory.staleHits) · miss \(cacheSummary.apiMemory.misses)"
                )
                diagnosticRow(
                    "媒体缓存",
                    "\(cacheSummary.progressiveMedia.entryCount) 段 · \(PlaybackNetworkDiagnosticFormat.formattedBytes(cacheSummary.progressiveMedia.estimatedBytes))"
                )
                diagnosticRow(
                    "图片缓存",
                    "\(cacheSummary.image.memoryEntryCount) 张 · \(PlaybackNetworkDiagnosticFormat.formattedBytes(cacheSummary.image.diskUsage))"
                )
            } else {
                Text("正在读取缓存基线...").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var probeSection: some View {
        let minutes = libraryStore.playbackCDNProbeRefreshIntervalMinutes
        let intervalTitle = (minutes >= 60 && minutes.isMultiple(of: 60)) ? "\(minutes / 60) 小时" : "\(minutes) 分钟"
        return Section("最近测速") {
            if let snapshot = libraryStore.playbackCDNProbeSnapshotForCurrentContext {
                let isExpired = snapshot.isExpired(freshnessInterval: libraryStore.playbackCDNProbeRefreshInterval)
                diagnosticRow("测速时间", snapshot.probedAt.formatted(date: .abbreviated, time: .shortened))
                diagnosticRow("有效状态", isExpired ? "已过期" : "有效")
                diagnosticRow("测速参考", snapshot.recommendedPreference?.title ?? "暂无参考")
                diagnosticRow("测速模式", snapshot.isWeakReferenceOnly ? "Host 裸探测弱参考" : "真实播放 URL 优先")
                if let rec = snapshot.recommendedPreference, let res = snapshot.result(for: rec) {
                    diagnosticRow("测速指标", res.formattedMetricsSummary)
                }
                if snapshot.isWeakReferenceOnly {
                    Label(
                        "本次没有真实播放地址，只能判断 Host 是否有响应；403/959 是 CDN 拒绝裸探测，不代表真实播放失败。",
                        systemImage: "exclamationmark.triangle"
                    ).font(.caption).foregroundStyle(.orange)
                }
                if !snapshot.results.isEmpty {
                    DisclosureGroup {
                        ForEach(snapshot.results.prefix(8)) { result in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    Image(systemName: result.didSucceed ? "checkmark.circle.fill" : "xmark.circle")
                                        .foregroundStyle(result.didSucceed ? .green : .secondary)
                                    Text(result.preference.title).lineLimit(1)
                                    Spacer(minLength: 8)
                                    if let af = result.addressFamily {
                                        Text(af.title).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                                    }
                                    Text(result.formattedMetricsSummary).font(.caption.monospacedDigit())
                                        .foregroundStyle(
                                            result.isThrottledThroughput
                                                ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)
                                        ).lineLimit(1)
                                }
                                HStack(spacing: 6) {
                                    Text(result.userFacingStatus)
                                    if let http = result.httpStatusTitle { Text(http) }
                                    if result.hostWasRewritten { Text("已重写 Host") }
                                    if result.isWeakReference { Text("弱参考") }
                                }.font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                if let probedHost = result.probedHost {
                                    Text(
                                        [probedHost, result.probePathDescription].compactMap { $0 }.joined(
                                            separator: " · ")
                                    ).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                                }
                            }
                        }
                    } label: {
                        Label("测速排行", systemImage: "list.number")
                    }
                }
                if isExpired {
                    Label("测速结果超过 \(intervalTitle)，自动 CDN 可能需要重新测速。", systemImage: "clock.badge.exclamationmark").font(
                        .caption
                    ).foregroundStyle(.orange)
                }
            } else {
                ContentUnavailableView(
                    "暂无 CDN 测速结果", systemImage: "network.slash", description: Text("进入我的页面执行一次 CDN 测速后，这里会显示推荐节点和延迟。"))
            }
        }
    }
    private var diagnosticsText: String {
        let player = diagnosticsStore.playerViewModel
        let env = PlaybackEnvironment.current
        let compat = CellularBiliTrafficCompatibility.currentState
        let srcDiag = player?.engineDiagnostics
        let resume = diagnosticsStore.resumeDiagnostics
        var lines = [
            "播放器网络诊断", "视频：\(diagnosticsStore.videoTitle)", "BVID：\(diagnosticsStore.metricsID)",
            "当前 CDN：\(libraryStore.effectivePlaybackCDNPreference.title)",
            "CDN 设置：\(libraryStore.playbackCDNPreference.title)",
            "网络协议：\(libraryStore.playbackNetworkAddressFamilyPreference.title)",
            "视频 Host：\(variant?.videoURL?.host ?? "未获取")", "音频 Host：\(variant?.audioURL?.host ?? "未获取")",
            "蜂窝网络线路策略：\(compat.userFacingStatus)；不代表运营商套餐免流承诺",
            "媒体域名归类：\(CellularBiliTrafficCompatibility.sourceHostSummary(videoHost: srcDiag?.sourceVideoHost, audioHost: srcDiag?.sourceAudioHost))",
        ]
        func addOpt(_ title: String, _ val: String?) { if let val, !val.isEmpty { lines.append("\(title)：\(val)") } }
        if compat.isActive,
            CellularBiliTrafficCompatibility.hasExternalMediaHost(
                videoHost: srcDiag?.sourceVideoHost, audioHost: srcDiag?.sourceAudioHost)
        {
            lines.append("外部媒体线路：当前使用，可能是没有 B站候选或播放兜底；请以运营商账单为准。")
        }
        if let currentHostSnapshot {
            lines.append(
                "当前 Host 历史：\(PlaybackNetworkDiagnosticFormat.playbackURLPreferenceSummary(currentHostSnapshot))")
        }
        if !playbackURLPreferenceSnapshots.isEmpty {
            lines.append("真实播放排行：")
            lines += playbackURLPreferenceSnapshots.prefix(6).map {
                "  \($0.host) · \(PlaybackNetworkDiagnosticFormat.playbackURLPreferenceSummary($0))"
            }
        }
        if !hlsBridgeSourceSnapshots.isEmpty {
            lines.append("HLSBridge 线路：")
            lines += hlsBridgeSourceSnapshots.prefix(8).map {
                "  #\($0.order) \($0.host) · \(PlaybackNetworkDiagnosticFormat.hlsBridgeSourceSummary($0))"
            }
        }
        lines += [
            "清晰度：\(variant?.title ?? "未选择")", "封装模式：\(PlaybackNetworkDiagnosticFormat.streamModeTitle(for: variant))",
            "编码：\(PlaybackNetworkDiagnosticFormat.nilIfEmpty(variant?.codec) ?? "未知")",
            "分辨率：\(PlaybackNetworkDiagnosticFormat.nilIfEmpty(variant?.resolution) ?? "未知")",
            "帧率：\(PlaybackNetworkDiagnosticFormat.frameRateTitle(for: variant))",
            "带宽：\(PlaybackNetworkDiagnosticFormat.bandwidthTitle(for: variant))",
            "视频详情耗时：\(PlaybackNetworkDiagnosticFormat.formattedMilliseconds(diagnosticsStore.detailLoadElapsedMilliseconds))",
            "播放地址耗时：\(PlaybackNetworkDiagnosticFormat.formattedMilliseconds(diagnosticsStore.playURLElapsedMilliseconds))",
            "相关推荐耗时：\(PlaybackNetworkDiagnosticFormat.formattedMilliseconds(diagnosticsStore.relatedElapsedMilliseconds))",
            "取流来源：\(PlaybackNetworkDiagnosticFormat.playURLSourceTitle(diagnosticsStore.lastPlayURLSource))",
            "续播来源：\(resume.sourceTitle)",
            "续播目标：\(PlaybackNetworkDiagnosticFormat.formattedResumeTime(resume.targetTime))",
            "续播 CID：\(resume.cid.map(String.init) ?? "未确定")", "续播状态：\(resume.statusTitle)", "续播原因：\(resume.reason)",
        ]
        if let s = performanceObserver.session {
            lines += [
                "总首帧：\(PlaybackNetworkDiagnosticFormat.formattedMilliseconds(s.firstFrameTotalMilliseconds))",
                "播放器首帧：\(PlaybackNetworkDiagnosticFormat.formattedMilliseconds(s.firstFramePlayerMilliseconds))",
                "启动取流来源：\(PlaybackNetworkDiagnosticFormat.startupPlayURLTitle(for: s))",
                "启动档位：\(PlaybackNetworkDiagnosticFormat.startupQualityTitle(s.startupQuality))",
                "目标档位：\(PlaybackNetworkDiagnosticFormat.startupQualityTitle(s.startupTargetQuality))",
                "PiliPlus 风格 AV1 取流：已启用", "HLS Route：\(PlaybackNetworkDiagnosticFormat.startupRoutePlanTitle(for: s))",
            ]
            if s.startupRoutePrebuildState != nil {
                lines.append("Route 预构建：\(PlaybackNetworkDiagnosticFormat.startupRoutePrebuildTitle(for: s))")
            }
            lines += [
                "启动包：\(PlaybackNetworkDiagnosticFormat.startupPackageTitle(for: s))",
                "首片预热：\(PlaybackNetworkDiagnosticFormat.startupRangeWarmTitle(for: s))",
            ]
            for (k, v) in [
                ("首帧调度", s.startupSchedulerMessage), ("播放反馈", s.networkMessage), ("首帧分段", s.startupBreakdownMessage),
                ("启动阶段空档", s.startupGapMessage), ("HLS 启动请求", s.hlsStartupMessage), ("启动决策", s.startupDecisionMessage),
            ] { addOpt(k, v) }
            if let ms = s.resumeApplyMilliseconds {
                lines.append("续播 Seek：\(PlaybackNetworkDiagnosticFormat.formattedMilliseconds(ms))")
            }
            if s.resumeRecoveryCount > 0 {
                lines.append("续播验证：\(s.resumeRecoveryCount) 次，慢 \(s.resumeRecoverySlowCount) 次")
            }
            if let ms = s.lastResumeRecoveryMilliseconds {
                lines.append("续播落点：\(PlaybackNetworkDiagnosticFormat.formattedMilliseconds(ms))")
            }
            lines.append("Seek 次数：\(s.seekCount)")
            if s.seekRecoveryCount > 0 { lines.append("Seek 恢复：\(s.seekRecoveryCount) 次") }
            if s.playbackRecoveryCount > 0 {
                lines.append("播放恢复：\(s.playbackRecoveryCount) 次，失败 \(s.playbackRecoveryFailureCount) 次")
            }
            addOpt("AccessLog", s.accessLogMessage)
            if s.speedBoostCount > 0 {
                lines.append("长按倍速：\(s.speedBoostCount) 次，中断 \(s.speedBoostInterruptionCount) 次")
            }
            if !s.timeline.isEmpty {
                lines.append("播放时间线：")
                lines += s.timeline.suffix(8).map { "  \($0.compactDescription)" }
            }
            for (k, v) in [
                ("最近 Seek", s.seekMessage), ("最近续播验证", s.resumeRecoveryMessage),
                ("最近手动续播", s.manualResumeRecoveryMessage), ("最近恢复", s.seekRecoveryMessage),
                ("最近播放恢复", s.playbackRecoveryMessage), ("最近倍速", s.speedBoostMessage),
            ] { addOpt(k, v) }
        }
        if let c = cacheSummary {
            lines += [
                "API SWR 缓存：\(c.apiMemory.count) 条，\(PlaybackNetworkDiagnosticFormat.formattedBytes(c.apiMemory.estimatedBytes))",
                "API SWR 命中：fresh \(c.apiMemory.hits)，stale \(c.apiMemory.staleHits)，miss \(c.apiMemory.misses)",
                "媒体缓存：\(c.progressiveMedia.entryCount) 段，\(PlaybackNetworkDiagnosticFormat.formattedBytes(c.progressiveMedia.estimatedBytes))",
                "图片缓存：\(c.image.memoryEntryCount) 张，\(PlaybackNetworkDiagnosticFormat.formattedBytes(c.image.diskUsage))",
            ]
        }
        let stateTitle = player.map(PlaybackNetworkPlayerDiagnosticSnapshot.playerStateTitle) ?? "等待播放器"
        lines += [
            "播放器状态：\(stateTitle)", "播放器引擎：\(srcDiag?.engineName ?? "未知")", "解码路径：\(srcDiag?.decodePath.title ?? "未知")",
        ]
        if let d = srcDiag {
            lines += [
                "实际编码：\(d.codec ?? "未知")", "请求硬解：\(d.hardwareDecodeRequested ? "是" : "否")",
                "硬解兼容：\(PlaybackNetworkPlayerDiagnosticSnapshot.hardwareCompatibilityTitle(d.isHardwareDecodeCompatible))",
                "异步硬解：\(d.asynchronousDecompressionEnabled ? "开启" : "关闭")",
            ]
            if d.hlsVideoVariantCount > 0 {
                lines.append("HLS 档位：\(PlaybackNetworkDiagnosticFormat.hlsVariantText(d))")
            }
        } else {
            lines += ["实际编码：未知", "请求硬解：未知", "硬解兼容：未知", "异步硬解：未知"]
        }
        lines += [
            "准备耗时：\(PlaybackNetworkDiagnosticFormat.formattedMilliseconds(player?.prepareElapsedMilliseconds))",
            "首帧耗时：\(PlaybackNetworkDiagnosticFormat.formattedMilliseconds(player?.firstFrameElapsedMilliseconds))",
            "缓冲次数：\(player?.bufferingCount ?? 0)",
            "最近缓冲：\(PlaybackNetworkDiagnosticFormat.formattedMilliseconds(player?.lastBufferingElapsedMilliseconds))",
            "网络类型：\(env.networkClass.diagnosticTitle)", "省电模式：\(env.isLowPowerModeEnabled ? "开启" : "关闭")",
            "温控限制：\(env.isThermallyConstrained ? "已触发" : "未触发")", "AVPlayer 启动链路优化：已启用", "PiliPlus 风格 AV1 取流：已启用",
        ]
        if let snap = libraryStore.playbackCDNProbeSnapshotForCurrentContext {
            lines += [
                "测速时间：\(snap.probedAt.formatted(date: .abbreviated, time: .shortened))",
                "测速参考：\(snap.recommendedPreference?.title ?? "暂无参考")",
                "测速模式：\(snap.isWeakReferenceOnly ? "Host 裸探测弱参考" : "真实播放 URL 优先")",
                "测速是否过期：\(snap.isExpired(freshnessInterval: libraryStore.playbackCDNProbeRefreshInterval) ? "是" : "否")",
            ]
            if snap.isWeakReferenceOnly { lines.append("测速说明：403/959 表示 CDN 拒绝裸探测，不代表真实播放失败；弱参考不会更新自动推荐。") }
            lines.append("测速结果：")
            lines += snap.results.prefix(8).map { r in
                "  \(r.preference.title) · \(r.probeMode.title) · \(r.httpStatusTitle ?? "无 HTTP") · \(r.elapsedMilliseconds.map { "\($0) ms" } ?? "无耗时") · \(r.hostWasRewritten ? "已重写 Host" : "未重写 Host") · \(r.isWeakReference ? "弱参考" : "可推荐") · \(r.userFacingStatus)"
            }
        }
        addOpt("播放器错误", player?.errorMessage)
        addOpt("降级信息", diagnosticsStore.playbackFallbackMessage)
        return lines.joined(separator: "\n")
    }
    private func copyDiagnostics() {
        UIPasteboard.general.string = diagnosticsText
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        AccessibilityNotification.Announcement("已复制诊断信息").post()
        let token = UUID()
        copiedMessageTask?.cancel()
        copiedMessageToken = token
        copiedMessage = "已复制诊断信息"
        copiedMessageTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, copiedMessageToken == token else { return }
            copiedMessage = nil
            copiedMessageTask = nil
            copiedMessageToken = nil
        }
    }
    private func probePlaybackCDN() {
        guard !isProbingPlaybackCDN else { return }
        let token = UUID()
        let metricsID = diagnosticsStore.metricsID
        let family = libraryStore.playbackNetworkAddressFamilyPreference
        var probeURLs: [URL] = []
        var seen = Set<String>()
        for url in [variant?.videoURL, variant?.audioURL].compactMap({ $0 })
        where seen.insert(url.absoluteString).inserted { probeURLs.append(url) }
        playbackCDNProbeTask?.cancel()
        playbackCDNProbeToken = token
        isProbingPlaybackCDN = true
        probeMessage = "正在测试 CDN 线路..."
        playbackCDNProbeTask = Task { @MainActor in
            let snapshot = await PlaybackCDNProbeService.recommendedSnapshot(
                addressFamilyPreference: family, playbackURLs: probeURLs)
            let (recommended, message): (PlaybackCDNPreference?, String) =
                if snapshot.isWeakReferenceOnly {
                    (nil, "没有当前播放地址，本次只做 Host 弱参考；403/959 不代表真实播放失败。")
                } else if let pref = snapshot.recommendedPreference, let res = snapshot.result(for: pref) {
                    (pref, "已推荐 \(pref.title)，\(res.formattedMetricsSummary)")
                } else { (nil, "未找到可用 CDN，已保留当前设置") }
            guard !Task.isCancelled, playbackCDNProbeToken == token, diagnosticsStore.metricsID == metricsID else {
                return
            }
            libraryStore.setPlaybackCDNProbeSnapshot(snapshot)
            if let recommended { libraryStore.setPlaybackCDNPreference(recommended) }
            probeMessage = message
            AccessibilityNotification.Announcement(message).post()
            playbackURLPreferenceSnapshots = PlaybackURLPreferenceStore.shared.rankedSnapshots(limit: 8)
            isProbingPlaybackCDN = false
            playbackCDNProbeTask = nil
            playbackCDNProbeToken = nil
        }
    }
    private func cancelPlaybackCDNProbe() {
        playbackCDNProbeTask?.cancel()
        playbackCDNProbeTask = nil
        playbackCDNProbeToken = nil
        isProbingPlaybackCDN = false
    }
    private func refreshHLSBridgeSources() async {
        guard let variant else {
            hlsBridgeSourceSnapshots = []
            return
        }
        let cdn = libraryStore.effectivePlaybackCDNPreference
        var urls: [URL] = []
        var seen = Set<URL>()
        for url
            in ([variant.videoURL] + (variant.videoStream?.backupPlayURLs(cdnPreference: cdn) ?? []) + [
                variant.audioURL
            ] + (variant.audioStream?.backupPlayURLs(cdnPreference: cdn) ?? [])).compactMap({ $0 })
        where seen.insert(url).inserted { urls.append(url) }
        hlsBridgeSourceSnapshots = urls.isEmpty ? [] : await LocalHLSBridge.sourceDiagnostics(for: urls)
    }
}
