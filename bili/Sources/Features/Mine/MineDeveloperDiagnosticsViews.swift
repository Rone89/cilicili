import SwiftUI
import UIKit

struct MineDeveloperDiagnosticsView: View {
    @AppStorage(PlaybackRecoveryTestSettings.showsPlayerMenuEntryKey) private var showsRecoveryTestEntry = false
    @AppStorage(PlaybackDeveloperMenuPolicy.showsPlayerDebugEntriesKey) private var showsPlayerDebugEntries = false
    let libraryStore: LibraryStore
    let api: BiliAPIClient
    var body: some View {
        Form {
            Section("诊断") {
                NavigationLink {
                    PerformanceAcceptanceSelfTestView(libraryStore: libraryStore).bottomBarBackButton()
                } label: {
                    PlainSettingsNavigationRow(title: "一键性能验收自测", subtitle: "自动测冷启、缓存、动态、接口与滚动帧率，一键复制报告")
                }.accessibilityIdentifier("mine.diagnostics.performanceSelfTest")
                MineSettingsToggle("显示自动恢复测试入口", info: "在视频的更多播放设置中显示自动恢复测试。", isOn: $showsRecoveryTestEntry)
                    .accessibilityIdentifier("mine.diagnostics.recoveryTestEntry")
                MineSettingsToggle(
                    "显示播放器调试与巡检入口", info: "在播放器的「播放设置」中显示弹幕稳定性巡检、播放性能诊断浮层与边缘遮罩开关。",
                    isOn: $showsPlayerDebugEntries
                ).accessibilityIdentifier("mine.diagnostics.playerDebugEntries")
                MineSettingsToggle(
                    "记录图片加载诊断", info: "只记录缓存、滚动和 CDN 的汇总数字，不记录图片、链接、账号或 Cookie。",
                    get: { libraryStore.remoteImageDiagnosticsEnabled },
                    set: { libraryStore.setRemoteImageDiagnosticsEnabled($0) })
                NavigationLink {
                    RemoteImageDiagnosticsView(libraryStore: libraryStore).bottomBarBackButton()
                } label: {
                    PlainSettingsNavigationRow(title: "图片加载诊断", subtitle: "缓存命中、CDN 节点和最近加载事件")
                }
                NavigationLink {
                    MineHomeRecommendDiagnosticsView().bottomBarBackButton()
                } label: {
                    PlainSettingsNavigationRow(title: "首页推荐诊断", subtitle: "推荐来源、请求状态和快照")
                }
                NavigationLink {
                    MinePlaybackSettingsView(libraryStore: libraryStore, api: api, mode: .developer)
                        .bottomBarBackButton()
                } label: {
                    PlainSettingsNavigationRow(title: "播放与网络诊断", subtitle: "播放性能、网络线路、导航时延和性能日志")
                }
                NavigationLink {
                    ResourceLoadingDiagnosticsView(libraryStore: libraryStore).bottomBarBackButton()
                } label: {
                    PlainSettingsNavigationRow(title: "资源加载诊断", subtitle: "资源命中、耗时和最近加载事件")
                }
                NavigationLink {
                    MineStartupAccelerationDiagnosticsView(libraryStore: libraryStore).bottomBarBackButton()
                } label: {
                    PlainSettingsNavigationRow(
                        title: "起播耗时与命中率汇总", subtitle: "各阶段 P50/P90 耗时、预解码池与 SWR 快照命中率")
                }.accessibilityIdentifier("mine.diagnostics.startupAcceleration")
                NavigationLink {
                    MineMainThreadHangDiagnosticsView(libraryStore: libraryStore).bottomBarBackButton()
                } label: {
                    PlainSettingsNavigationRow(
                        title: "主线程卡顿与崩溃诊断", subtitle: "MetricKit 系统级卡顿、崩溃与异常调用栈")
                }.accessibilityIdentifier("mine.diagnostics.hangDiagnostics")
                NavigationLink {
                    MineStabilityDiagnosticsView(libraryStore: libraryStore).bottomBarBackButton()
                } label: {
                    PlainSettingsNavigationRow(
                        title: "闪退与内存水位诊断", subtitle: "默认关闭；开启后记录前台异常退出归因、内存趋势与诊断导出")
                }.accessibilityIdentifier("mine.diagnostics.stabilityAndMemory")
            }
            Section("实验开关") {
                MineSettingsToggle(
                    "动态评论点击区域可视化", info: "用半透明色块标示动态详情和评论弹窗中的回复与独立操作区域。",
                    get: { libraryStore.dynamicCommentHitAreaVisualizationExperimentEnabled },
                    set: { libraryStore.setDynamicCommentHitAreaVisualizationExperimentEnabled($0) })
                MineSettingsToggle(
                    "断点续播预热", info: "从上次进度继续播放时，提前准备目标片段。",
                    get: { libraryStore.resourceLoadingResumePacketWarmupEnabled },
                    set: { libraryStore.setResourceLoadingResumePacketWarmupEnabled($0) })
                MineSettingsToggle(
                    "可播放降级限时实验", info: "已有可播放低档位后，完整取流最多再等待 650ms。",
                    get: { libraryStore.playbackPlayableFallbackDeadlineExperimentEnabled },
                    set: { libraryStore.setPlaybackPlayableFallbackDeadlineExperimentEnabled($0) })
            }
            Section("缓存与资源") {
                NavigationLink {
                    ResourceCacheManagementView(mode: .developer).bottomBarBackButton()
                } label: {
                    PlainSettingsNavigationRow(title: "资源缓存实现", subtitle: "详细占用、缓存上限和分类清理")
                }
            }
            Section {
                Text("这些选项主要用于问题定位和新功能验证。普通使用时建议保持关闭，并让 App 使用自动策略。").appTypography(
                    .settingsSubtitle, fallback: .caption
                ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.mineSettingsFormChrome(title: "开发者诊断", tint: libraryStore.appTintColor)
    }
}

struct MineHomeRecommendDiagnosticsView: View {
    @EnvironmentObject private var diagnosticsStore: HomeRecommendDiagnosticsStore
    @Environment(LibraryStore.self) private var libraryStore
    @ObservedObject private var feedbackStore = HomeRecommendFeedbackCenter.shared
    @ObservedObject private var baselineMetricsStore = StageOneBaselineMetricsStore.shared
    private var snapshot: HomeRecommendDiagnosticsSnapshot { diagnosticsStore.snapshot }
    private var storySnapshot: StoryFeedDiagnosticsSnapshot { diagnosticsStore.storySnapshot }
    var body: some View {
        let netSummary = baselineMetricsStore.history.networkSummary(
            excludingLaunchStartedAt: baselineMetricsStore.snapshot.launchStartedAt)
        Form {
            Section("最近一次请求") {
                LabeledContent("状态", value: snapshot.status.title)
                LabeledContent("来源", value: snapshot.source.title)
                LabeledContent("接口", value: snapshot.endpoint.isEmpty ? "-" : snapshot.endpoint)
                LabeledContent("Profile", value: snapshot.profile.isEmpty ? "-" : snapshot.profile)
                LabeledContent("请求时间", value: formattedDate(snapshot.requestStartedAt))
                LabeledContent("完成时间", value: formattedDate(snapshot.responseFinishedAt))
                LabeledContent(
                    "请求耗时", value: formattedDuration(from: snapshot.requestStartedAt, to: snapshot.responseFinishedAt))
            }
            Section("视频流（Story 推荐）") {
                LabeledContent("状态", value: storySnapshot.status.title)
                LabeledContent(
                    "当前模式",
                    value: storySnapshot.fallbackTriggered
                        ? "已回退普通推荐" : (storySnapshot.status == .succeeded ? "官方 Story 推荐流" : "-"))
                LabeledContent("接口", value: storySnapshot.endpoint.isEmpty ? "/x/v2/feed/index/story" : storySnapshot.endpoint)
                LabeledContent("Profile", value: storySnapshot.profile.isEmpty ? "-" : storySnapshot.profile)
                LabeledContent("身份", value: storySnapshot.authMode.isEmpty ? "-" : storySnapshot.authMode)
                LabeledContent(
                    "access_key / buvid",
                    value: "\(yesNo(storySnapshot.hasAccessKey)) / \(yesNo(storySnapshot.hasBuvid))")
                LabeledContent("display_id", value: formattedInt(storySnapshot.displayID))
                LabeledContent(
                    "原始 / 有效 / 过滤广告",
                    value:
                        "\(formattedInt(storySnapshot.rawCount)) / \(formattedInt(storySnapshot.organicCount)) / \(formattedInt(storySnapshot.filteredAdCount))")
                LabeledContent(
                    "累计请求 / 成功 / 失败",
                    value: "\(storySnapshot.requestCount) / \(storySnapshot.successCount) / \(storySnapshot.failureCount)")
                LabeledContent("最近完成", value: formattedDate(storySnapshot.responseFinishedAt))
                LabeledContent(
                    "耗时", value: formattedDuration(from: storySnapshot.requestStartedAt, to: storySnapshot.responseFinishedAt))
                if storySnapshot.fallbackTriggered {
                    LabeledContent("回退原因", value: storySnapshot.fallbackReason ?? "-")
                    LabeledContent("回退时间", value: formattedDate(storySnapshot.fallbackAt))
                }
                if let errorMessage = storySnapshot.errorMessage, !errorMessage.isEmpty {
                    Text(errorMessage).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            if let keyCounts = snapshot.keyCounts, !keyCounts.isEmpty {
                Section("请求计数") {
                    ForEach(keyCounts.keys.sorted(), id: \.self) { key in
                        LabeledContent(key, value: String(keyCounts[key] ?? 0))
                    }
                }
            }
            Section("启动基线") {
                LabeledContent(
                    "首页可交互", value: formattedMs(baselineMetricsStore.snapshot.homeFirstInteractiveMilliseconds))
                LabeledContent("首页首批数据", value: formattedMs(baselineMetricsStore.snapshot.homeFirstDataMilliseconds))
                LabeledContent("动态首批数据", value: formattedMs(baselineMetricsStore.snapshot.dynamicFirstDataMilliseconds))
                LabeledContent(
                    "启动预热开始", value: formattedMs(baselineMetricsStore.snapshot.startupWarmupStartedMilliseconds))
                LabeledContent(
                    "启动预热完成", value: formattedMs(baselineMetricsStore.snapshot.startupWarmupFinishedMilliseconds))
            }
            Section {
                LabeledContent("本次原始变化", value: baselineMetricsStore.snapshot.networkRawChangeCount.formatted())
                LabeledContent("本次刷新批次", value: baselineMetricsStore.snapshot.networkRefreshBatchCount.formatted())
                LabeledContent("历史样本", value: netSummary.sessionCount.formatted())
                LabeledContent(
                    "平均变化",
                    value: netSummary.sessionCount > 0
                        ? netSummary.averageRawChangeCount.formatted(.number.precision(.fractionLength(1))) : "-")
                LabeledContent(
                    "平均刷新",
                    value: netSummary.sessionCount > 0
                        ? netSummary.averageRefreshBatchCount.formatted(.number.precision(.fractionLength(1))) : "-")
                LabeledContent("合并率", value: netSummary.coalescingRatePercent.map { "\($0)%" } ?? "-")
            } header: {
                Text("网络路径稳定")
            } footer: {
                Text("历史汇总不包含本次尚未结束的启动；本次数据会在下次启动后计入。")
            }
            if snapshot.fallbackFromSource != nil || snapshot.fallbackReason != nil {
                Section("兜底") {
                    LabeledContent("原来源", value: snapshot.fallbackFromSource?.title ?? "-")
                    LabeledContent("原因", value: snapshot.fallbackReason ?? "-")
                    LabeledContent("时间", value: formattedDate(snapshot.fallbackAt))
                    if let errorMessage = snapshot.fallbackErrorMessage, !errorMessage.isEmpty {
                        Text(errorMessage).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
            Section("账号状态") {
                LabeledContent("身份", value: snapshot.authMode)
                LabeledContent("登录", value: yesNo(snapshot.isLoggedIn))
                LabeledContent("游客推荐", value: yesNo(snapshot.guestModeEnabled))
                LabeledContent("access_key", value: yesNo(snapshot.hasAccessKey))
                LabeledContent("SESSDATA", value: yesNo(snapshot.hasSESSDATA))
                LabeledContent("DedeUserID", value: yesNo(snapshot.hasDedeUserID))
                LabeledContent("buvid", value: yesNo(snapshot.hasBuvid))
                LabeledContent("buvid_fp", value: yesNo(snapshot.hasBuvidFP))
                LabeledContent("缓存身份", value: snapshot.identityKey.isEmpty ? "-" : snapshot.identityKey)
                if snapshot.source == .app, snapshot.isLoggedIn, !snapshot.guestModeEnabled, !snapshot.hasAccessKey {
                    Label(
                        "缺少移动端 access_key，App 推荐会弱于 PiliPlus/PiliPod。请优先用“App 短信验证码登录”。",
                        systemImage: "exclamationmark.triangle"
                    ).font(.footnote).foregroundStyle(.orange)
                }
            }
            Section("刷新游标") {
                LabeledContent("idx", value: formattedInt(snapshot.requestedIndex))
                LabeledContent("nextIdx", value: formattedInt(snapshot.nextIndex))
                LabeledContent("nextIdx 来源", value: snapshot.nextIndexSource ?? "-")
                LabeledContent("指纹", value: snapshot.fingerprintSource ?? "-")
                LabeledContent("会话", value: snapshot.sessionSource ?? "-")
            }
            if snapshot.appKeyHeader != nil || snapshot.signedAppKey != nil || snapshot.requestProfile != nil {
                Section("App 请求") {
                    LabeledContent("header app-key", value: snapshot.appKeyHeader ?? "-")
                    LabeledContent("signed appkey", value: snapshot.signedAppKey ?? "-")
                    LabeledContent("版本", value: snapshot.appVersion ?? "-")
                    LabeledContent("build", value: snapshot.build ?? "-")
                    LabeledContent("网络", value: snapshot.network ?? "-")
                    if let requestProfile = snapshot.requestProfile, !requestProfile.isEmpty {
                        Text(requestProfile).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
            Section("返回内容") {
                LabeledContent("原始卡片", value: formattedInt(snapshot.rawCount))
                LabeledContent("视频卡片", value: formattedInt(snapshot.videoCardCount))
                LabeledContent("展示视频", value: formattedInt(snapshot.videoCount))
                LabeledContent("直播卡片", value: formattedInt(snapshot.liveCardCount))
                LabeledContent("丢弃卡片", value: formattedInt(snapshot.droppedCardCount))
                LabeledContent("推荐理由", value: formattedInt(snapshot.recommendReasonCount))
            }
            if let errorMessage = snapshot.errorMessage, !errorMessage.isEmpty {
                Section("错误") { Text(errorMessage).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled) }
            }
            Section("行为反馈") {
                LabeledContent("曝光", value: String(feedbackStore.snapshot.exposureCount))
                LabeledContent("点击", value: String(feedbackStore.snapshot.clickCount))
                LabeledContent("有效播放", value: String(feedbackStore.snapshot.playProgressCount))
                LabeledContent("更新时间", value: formattedDate(feedbackStore.snapshot.updatedAt))
            }
            Section("诊断文件") {
                LabeledContent("推荐", value: HomeRecommendDiagnosticsStore.latestSnapshotURL.lastPathComponent)
                LabeledContent("Story", value: HomeRecommendDiagnosticsStore.latestStorySnapshotURL.lastPathComponent)
                LabeledContent("反馈", value: HomeRecommendFeedbackCenter.latestSnapshotURL.lastPathComponent)
                LabeledContent("基线", value: StageOneBaselineMetricsStore.latestSnapshotURL.lastPathComponent)
                LabeledContent("历史", value: StageOneBaselineMetricsStore.historyURL.lastPathComponent)
                ShareLink(item: HomeRecommendDiagnosticsStore.latestStorySnapshotURL) {
                    Label("导出 Story 诊断", systemImage: "square.and.arrow.up")
                }
                ShareLink(item: StageOneBaselineMetricsStore.historyURL) {
                    Label("导出性能历史", systemImage: "square.and.arrow.up")
                }
            }
        }.mineSettingsFormChrome(title: "推荐诊断", tint: libraryStore.appTintColor)
    }
    private func yesNo(_ value: Bool) -> String { value ? "是" : "否" }
    private func formattedInt(_ value: Int?) -> String { value.map(String.init) ?? "-" }
    private func formattedDate(_ date: Date?) -> String { date?.formatted(date: .numeric, time: .standard) ?? "-" }
    private func formattedDuration(from start: Date?, to end: Date?) -> String {
        guard let start, let end else { return "-" }
        return "\(max(0, Int((end.timeIntervalSince(start) * 1_000).rounded()))) ms"
    }
    private func formattedMs(_ value: Int?) -> String { value.map { "\($0) ms" } ?? "-" }
}

struct PlayerPerformanceLogView: View {
    @Environment(LibraryStore.self) private var libraryStore
    @StateObject private var store = PlayerPerformanceStore.shared
    @State private var didCopy = false
    var body: some View {
        let reportableSessions = store.sessions.filter(PlayerPerformanceCopyTextFormatter.isReportableSession)
        let detailNavigationSnapshots = navigationSnapshots
        let empty = store.events.isEmpty && store.sessions.isEmpty && detailNavigationSnapshots.isEmpty
        List {
            if empty {
                ContentUnavailableView(
                    "暂无播放记录", systemImage: "speedometer", description: Text("播放视频后会在这里记录首帧、缓冲、拖动恢复与导航耗时，方便排查播放体验问题。"))
            } else {
                let sampleGroups = store.startupSampleGroups()
                if !sampleGroups.isEmpty {
                    Section("启动样本") {
                        ForEach(Array(sampleGroups.enumerated()), id: \.element.id) { index, group in
                            PlayerPerformanceSampleGroupRow(
                                group: group, isRecommended: index == 0 && group.hasSufficientSamples)
                        }
                    }
                }
                if !reportableSessions.isEmpty {
                    let exceptionSessions = reportableSessions.filter {
                        $0.failureMessage != nil || $0.bufferCount >= 2 || $0.seekCount >= 12
                            || $0.resumeRecoverySlowCount > 0 || $0.seekRecoverySlowCount > 0
                            || ($0.accessLogStallCount ?? 0) > 0
                    }
                    if !exceptionSessions.isEmpty {
                        Section("最近异常") {
                            ForEach(exceptionSessions.prefix(5)) { PlayerPerformanceExceptionRow(session: $0) }
                        }
                    }
                    Section("最近视频") { ForEach(reportableSessions) { PlayerPerformanceSessionRow(session: $0) } }
                }
                if !detailNavigationSnapshots.isEmpty {
                    Section("详情导航时延") {
                        ForEach(Array(detailNavigationSnapshots.enumerated()), id: \.offset) { _, snapshot in
                            VideoDetailNavigationLatencySnapshotRow(snapshot: snapshot)
                        }
                    }
                }
                Section("最近 \(store.events.count) 条") {
                    ForEach(store.events.reversed()) { PlayerPerformanceEventRow(event: $0) }
                }
            }
        }.tint(libraryStore.appTintColor).listStyle(.insetGrouped).nativeTopScrollEdgeEffect()
            .onAppear { store.beginLiveUIObservation() }
            .onDisappear { store.endLiveUIObservation() }
            .visibleInlineNavigationTitle("播放性能日志").toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        UIPasteboard.general.string = [
                            store.performanceLogCopyText(),
                            VideoDetailNavigationLatencyReportFormatter.copyText(detailNavigationSnapshots),
                        ].filter { !$0.isEmpty }.joined(separator: "\n\n")
                        didCopy = true
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 1_200_000_000)
                            didCopy = false
                        }
                    } label: {
                        Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                    }.tint(.primary).foregroundStyle(.primary).disabled(empty)
                        .accessibilityLabel(didCopy ? "已复制性能日志" : "复制性能日志")
                    Button {
                        store.clear()
                        PlaybackDetailPerformanceMonitor.shared.clear()
                    } label: {
                        Image(systemName: "trash")
                    }.tint(.primary).foregroundStyle(.primary).disabled(empty).accessibilityLabel("清空性能日志")
                }
            }
    }
    private var navigationSnapshots: [PlaybackDetailPerformanceSnapshot] {
        guard libraryStore.videoDetailNavigationLatencyDiagnosticsEnabled else { return [] }
        return PlaybackDetailPerformanceMonitor.shared.recentSnapshots().filter {
            $0.context.kind == .video || $0.context.kind == .pgc
        }
    }
}

private enum PlayerPerformanceMetricText {
    static let twoColumns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
    static func millisecondsText(_ value: Int?) -> String {
        guard let value else { return "-" }
        return value >= 1000 ? String(format: "%.2fs", Double(value) / 1000) : "\(value)ms"
    }
    static func metricColor(_ value: Int?) -> Color {
        guard let value else { return .secondary }
        if value >= 2500 { return .red }
        return value >= 1400 ? .orange : .green
    }
    static func msCell(_ title: String, _ milliseconds: Int?, icon: String) -> some View {
        cell(title, millisecondsText(milliseconds), color: metricColor(milliseconds), icon: icon)
    }
    static func cell(_ title: String, _ value: String, color: Color, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption2).foregroundStyle(.secondary)
                Text(value).font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(color)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PlayerPerformanceSampleGroupRow: View {
    let group: PlayerPerformanceSampleGroup
    let isRecommended: Bool
    var body: some View {
        let headerColor: Color =
            (group.failedCount > 0 || group.slowStartupCount > 1 || group.accessLogStallCount > 0)
            ? .orange : (isRecommended ? .green : .primary)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(group.title, systemImage: isRecommended ? "checkmark.seal.fill" : "chart.bar.xaxis").font(
                    .subheadline.weight(.semibold)
                ).foregroundStyle(headerColor).lineLimit(1)
                Spacer(minLength: 8)
                if isRecommended { Text("样本较优").font(.caption2.weight(.semibold)).foregroundStyle(.green) }
            }
            Text(group.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            LazyVGrid(columns: PlayerPerformanceMetricText.twoColumns, alignment: .leading, spacing: 8) {
                PlayerPerformanceMetricText.msCell("平均首帧", group.averageFirstFrameMilliseconds, icon: "bolt.fill")
                PlayerPerformanceMetricText.msCell("首帧 P50", group.p50FirstFrameMilliseconds, icon: "chart.bar")
                PlayerPerformanceMetricText.msCell("首帧 P90", group.p90FirstFrameMilliseconds, icon: "chart.bar.fill")
                PlayerPerformanceMetricText.msCell(
                    "播放器首帧", group.averagePlayerFirstFrameMilliseconds, icon: "play.rectangle")
                PlayerPerformanceMetricText.msCell("播放地址", group.averagePlayURLMilliseconds, icon: "link")
                PlayerPerformanceMetricText.msCell("Prepare", group.averagePrepareMilliseconds, icon: "gear")
                PlayerPerformanceMetricText.msCell(
                    "Seek 恢复", group.averageSeekRecoveryMilliseconds, icon: "speedometer")
                let coverage = group.averageSeekBufferReadyCoveragePercent
                PlayerPerformanceMetricText.cell(
                    "Seek 缓冲", coverage.map { "\($0)%" } ?? "-",
                    color: coverage.map { $0 < 70 ? .orange : .green } ?? .secondary,
                    icon: "gauge.with.dots.needle.67percent")
                let kbps = group.averageObservedBitrateKilobitsPerSecond
                let bitrateText: String = {
                    guard let kbps, kbps > 0 else { return "-" }
                    return kbps >= 1_000 ? String(format: "%.1fMbps", Double(kbps) / 1_000) : "\(kbps)Kbps"
                }()
                PlayerPerformanceMetricText.cell(
                    "实际码率", bitrateText, color: (kbps ?? 0) <= 0 ? .secondary : ((kbps ?? 0) < 900 ? .orange : .green),
                    icon: "dot.radiowaves.left.and.right")
            }
            if group.issueCount > 0 {
                Text(issueSummary).font(.caption2).foregroundStyle(group.failedCount > 0 ? .red : .orange).lineLimit(2)
            }
        }.padding(.vertical, 6)
    }
    private var issueSummary: String {
        [
            group.slowStartupCount > 0 ? "慢启动 \(group.slowStartupCount)" : nil,
            group.failedCount > 0 ? "失败 \(group.failedCount)" : nil,
            group.bufferCount > 0 ? "缓冲 \(group.bufferCount)" : nil,
            group.seekRecoverySlowCount > 0 ? "Seek 慢恢复 \(group.seekRecoverySlowCount)" : nil,
            group.accessLogStallCount > 0 ? "系统 Stall \(group.accessLogStallCount)" : nil,
            group.speedBoostInterruptionCount > 0 ? "倍速中断 \(group.speedBoostInterruptionCount)" : nil,
        ].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct PlayerPerformanceSessionRow: View {
    let session: PlayerPerformanceSession
    var body: some View {
        let hasWarning =
            session.bufferCount > 0 || session.resumeRecoverySlowCount > 0 || session.seekRecoverySlowCount > 0
            || (session.accessLogStallCount ?? 0) > 0
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(session.title ?? session.metricsID).font(.subheadline.weight(.semibold)).lineLimit(2)
                Spacer(minLength: 8)
                Text(session.lastUpdatedAt, style: .time).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: PlayerPerformanceMetricText.twoColumns, alignment: .leading, spacing: 8) {
                PlayerPerformanceMetricText.msCell("总首帧", session.firstFrameTotalMilliseconds, icon: "bolt.fill")
                PlayerPerformanceMetricText.msCell(
                    "播放器首帧", session.firstFramePlayerMilliseconds, icon: "play.rectangle")
                PlayerPerformanceMetricText.msCell(
                    "详情", session.detailLoadMilliseconds, icon: "doc.text.magnifyingglass")
                PlayerPerformanceMetricText.msCell("播放地址", session.playURLMilliseconds, icon: "link")
                PlayerPerformanceMetricText.msCell("Prepare", session.prepareMilliseconds, icon: "gear")
                PlayerPerformanceMetricText.msCell(
                    "续播 Seek", session.resumeApplyMilliseconds, icon: "clock.arrow.circlepath")
                PlayerPerformanceMetricText.msCell(
                    "续播落点", session.lastResumeRecoveryMilliseconds, icon: "checkmark.circle")
            }
            HStack(spacing: 8) {
                Label("\(session.bufferCount) 次缓冲", systemImage: "hourglass")
                if session.resumeRecoveryCount > 0 {
                    Label("\(session.resumeRecoveryCount) 次续播验证", systemImage: "checkmark.circle")
                }
                if session.seekRecoveryCount > 0 {
                    Label("\(session.seekRecoveryCount) 次 Seek 恢复", systemImage: "speedometer")
                }
                if let detailSourceMessage = session.detailSourceMessage { Text(detailSourceMessage).lineLimit(1) }
                if let selectedQualityMessage = session.selectedQualityMessage {
                    Text(selectedQualityMessage).lineLimit(1)
                }
            }.font(.caption).foregroundStyle(hasWarning ? .orange : .secondary)
            if let cdnHostMessage = session.cdnHostMessage {
                Label(cdnHostMessage, systemImage: "network").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            optionalMessage(session.networkMessage, lineLimit: 2)
            optionalMessage(session.hlsStartupMessage, lineLimit: 2)
            optionalMessage(session.startupSchedulerMessage, lineLimit: 2)
            optionalMessage(
                session.accessLogMessage, color: (session.accessLogStallCount ?? 0) > 0 ? .orange : .secondary,
                lineLimit: 3)
            optionalMessage(session.mediaCacheMessage, lineLimit: 2)
            optionalMessage(session.manifestStageMessage, lineLimit: 3)
            optionalMessage(session.prepareStageMessage, lineLimit: 2)
            optionalMessage(session.qualitySupplementMessage, color: .orange, lineLimit: 3)
            optionalMessage(
                session.resumeRecoveryMessage, color: session.resumeRecoverySlowCount > 0 ? .orange : .secondary,
                lineLimit: 3)
            optionalMessage(
                session.seekRecoveryMessage, color: session.seekRecoverySlowCount > 0 ? .orange : .secondary,
                lineLimit: 3)
            optionalMessage(
                session.playbackRecoveryMessage, color: session.playbackRecoveryFailureCount > 0 ? .orange : .secondary,
                lineLimit: 3)
            if !session.timeline.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("时间线").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(session.timeline.suffix(6)) { entry in
                        Text(entry.compactDescription).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            if let failureMessage = session.failureMessage {
                Label(failureMessage, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
                    .lineLimit(2)
            }
        }.padding(.vertical, 6)
    }
    @ViewBuilder private func optionalMessage(_ message: String?, color: Color = .secondary, lineLimit: Int)
        -> some View
    { if let message { Text(message).font(.caption2.monospacedDigit()).foregroundStyle(color).lineLimit(lineLimit) } }
}

private struct PlayerPerformanceExceptionRow: View {
    let session: PlayerPerformanceSession
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Label(session.title ?? session.metricsID, systemImage: exceptionIcon).font(
                    .subheadline.weight(.semibold)
                ).lineLimit(2)
                Spacer(minLength: 8)
                Text(session.lastUpdatedAt, style: .time).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text(exceptionSummary).font(.caption).foregroundStyle(session.failureMessage != nil ? .red : .orange)
                .lineLimit(2)
            if let last = session.timeline.last {
                Text(last.compactDescription).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
        }.padding(.vertical, 4)
    }
    private var exceptionIcon: String {
        if session.failureMessage != nil { return "exclamationmark.triangle" }
        if session.bufferCount >= 2 { return "hourglass" }
        if session.resumeRecoverySlowCount > 0 { return "clock.arrow.circlepath" }
        if session.seekRecoverySlowCount > 0 { return "speedometer" }
        return (session.accessLogStallCount ?? 0) > 0 ? "dot.radiowaves.left.and.right" : "forward.frame"
    }
    private var exceptionSummary: String {
        if let failureMessage = session.failureMessage { return failureMessage }
        if session.bufferCount >= 2 { return "缓冲 \(session.bufferCount) 次，建议检查 CDN 或降低启动画质。" }
        if session.resumeRecoverySlowCount > 0 { return "续播落点偏慢 \(session.resumeRecoverySlowCount) 次，已进入更保守的开播保护策略。" }
        if session.seekRecoverySlowCount > 0 { return "Seek 恢复偏慢 \(session.seekRecoverySlowCount) 次，建议检查缓冲覆盖或降低画质。" }
        if let stalls = session.accessLogStallCount, stalls > 0 {
            return "系统 AccessLog 记录 stall \(stalls) 次，建议复测 CDN 或降低开播画质。"
        }
        return "Seek \(session.seekCount) 次，已进入更保守的播放保护策略。"
    }
}

private struct PlayerPerformanceEventRow: View {
    let event: PlayerPerformanceEvent
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Label(event.kind.title, systemImage: systemImage(for: event.kind)).font(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                Text(event.date, style: .time).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            if let title = event.title, !title.isEmpty {
                Text(title).font(.caption).foregroundStyle(.primary).lineLimit(2)
            }
            HStack(spacing: 8) {
                Text(event.metricsID).font(.caption2.monospaced()).foregroundStyle(.tertiary).lineLimit(1)
                if let message = event.message, !message.isEmpty {
                    Text(message).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }.padding(.vertical, 4)
    }
    private func systemImage(for kind: PlayerPerformanceEvent.Kind) -> String {
        switch kind {
        case .routeOpen: "arrow.up.forward.app"
        case .detailLoadStart, .detailLoaded: "doc.text.magnifyingglass"
        case .playURLStart, .playURLLoaded: "link"
        case .playerCreated: "play.rectangle"
        case .prepareRequested, .mediaPrepared, .prepareReturned: "gear"
        case .playRequested: "play.fill"
        case .firstFrame: "bolt.fill"
        case .startupBreakdown: "chart.bar.xaxis"
        case .startupScheduler: "arrow.triangle.branch"
        case .buffering: "hourglass"
        case .network: "network"
        case .accessLog: "dot.radiowaves.left.and.right"
        case .decodeLog: "cpu"
        case .mediaCache: "externaldrive.fill.badge.checkmark"
        case .playbackHitch, .seekRecovery: "speedometer"
        case .manifestStage: "waveform.path.ecg.rectangle"
        case .qualitySupplement: "arrow.triangle.2.circlepath"
        case .resumeDecision: "clock.arrow.circlepath"
        case .resumeRecovery: "checkmark.circle"
        case .manualResumeRecovery: "play.circle"
        case .seek: "forward.frame"
        case .speedBoost: "forward.fill"
        case .playbackRecovery: "arrow.trianglehead.2.clockwise"
        case .failed: "exclamationmark.triangle"
        }
    }
}

struct VideoDetailNavigationLatencySnapshotRow: View {
    let snapshot: PlaybackDetailPerformanceSnapshot
    var body: some View {
        let reportEvents = snapshot.events.filter { $0.milestone.isNavigationReportMilestone }
        VStack(alignment: .leading, spacing: 5) {
            Text(snapshot.context.title ?? snapshot.context.mediaID).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(snapshot.navigationExperimentSummary).font(.caption).foregroundStyle(.secondary)
            ForEach(Array(reportEvents.enumerated()), id: \.offset) { _, event in
                HStack(spacing: 8) {
                    Text(event.milestone.navigationReportTitle)
                    Spacer(minLength: 8)
                    let timing = VideoDetailNavigationLatencyTiming.presentation(for: event, in: snapshot)
                    Text(timing.displayText).foregroundStyle(timing.isSlow ? .orange : .secondary)
                }.font(.caption.monospacedDigit())
            }
        }.padding(.vertical, 3)
    }
}

enum VideoDetailNavigationLatencyReportFormatter {
    static func copyText(_ snapshots: [PlaybackDetailPerformanceSnapshot]) -> String {
        guard !snapshots.isEmpty else { return "" }
        return (["[视频详情导航时延]"] + snapshots.flatMap(snapshotLines)).joined(separator: "\n")
    }
    private static func snapshotLines(_ snapshot: PlaybackDetailPerformanceSnapshot) -> [String] {
        let title = snapshot.context.title ?? snapshot.context.mediaID
        let group = snapshot.navigationExperimentGroupTitle.map { " group=\($0)" } ?? ""
        let header = "\n\(title) total=\(snapshot.durationMilliseconds)ms\(group)"
        let events = snapshot.events.compactMap { event -> String? in
            guard event.milestone.isNavigationReportMilestone else { return nil }
            let timing = VideoDetailNavigationLatencyTiming.presentation(for: event, in: snapshot)
            let slow = timing.isSlow ? " slow" : ""
            let detail = event.detail.map { " \($0)" } ?? ""
            return
                "\(event.milestone.rawValue) \(timing.copyText) elapsed=\(event.elapsedMilliseconds)ms\(slow)\(detail)"
        }
        return [header] + events
    }
}

private enum VideoDetailNavigationLatencyTiming {
    struct Presentation {
        let displayText, copyText: String
        let durationMilliseconds: Int?
        let milestone: PlaybackDetailPerformanceMilestone
        let isLatency: Bool
        var isSlow: Bool {
            guard isLatency, let durationMilliseconds else { return false }
            return durationMilliseconds >= milestone.navigationSlowThresholdMilliseconds
        }
    }
    static func presentation(
        for event: PlaybackDetailPerformanceEventRecord, in snapshot: PlaybackDetailPerformanceSnapshot
    ) -> Presentation {
        switch event.milestone {
        case .navigationRequested:
            return make(event, display: "进入 0ms", copy: "phase=0ms", duration: 0, isLatency: true)
        case .navigationBackRequested:
            return make(event, display: "用户操作", copy: "action", duration: nil, isLatency: false)
        case .returnedPageVisible:
            guard let duration = backToVisibleMilliseconds(from: event.detail) else {
                return make(event, display: "返回耗时未知", copy: "back=unknown", duration: nil, isLatency: false)
            }
            return make(
                event, display: "返回 \(duration)ms", copy: "back=\(duration)ms", duration: duration, isLatency: true)
        case .pageDisappeared:
            if let disappearIndex = snapshot.events.lastIndex(of: event),
                let backRequestIndex = snapshot.events[..<disappearIndex].lastIndex(where: {
                    $0.milestone == .navigationBackRequested
                })
            {
                let backRequest = snapshot.events[backRequestIndex]
                let wasConsumed = snapshot.events[(backRequestIndex + 1)..<disappearIndex].contains {
                    $0.milestone == .returnedPageVisible
                }
                if !wasConsumed {
                    let duration = max(event.elapsedMilliseconds - backRequest.elapsedMilliseconds, 0)
                    return make(
                        event, display: "返回 \(duration)ms", copy: "back=\(duration)ms", duration: duration,
                        isLatency: true)
                }
            }
            return make(
                event, display: "停留 \(event.deltaMilliseconds)ms", copy: "dwell=\(event.deltaMilliseconds)ms",
                duration: event.deltaMilliseconds, isLatency: false)
        case .backgroundRenderFreezeReleased:
            guard
                let returnBoundary = snapshot.events.last(where: {
                    ($0.milestone == .returnedPageVisible || $0.milestone == .navigationBackRequested)
                        && $0.elapsedMilliseconds <= event.elapsedMilliseconds
                })
            else { return make(event, display: "恢复耗时未知", copy: "resume=unknown", duration: nil, isLatency: false) }
            let duration = max(event.elapsedMilliseconds - returnBoundary.elapsedMilliseconds, 0)
            return make(
                event, display: "恢复 \(duration)ms", copy: "resume=\(duration)ms", duration: duration, isLatency: true)
        default:
            guard let navigationStart = snapshot.events.first(where: { $0.milestone == .navigationRequested }) else {
                return make(
                    event, display: "+\(event.deltaMilliseconds)ms", copy: "delta=\(event.deltaMilliseconds)ms",
                    duration: event.deltaMilliseconds, isLatency: false)
            }
            let duration = max(event.elapsedMilliseconds - navigationStart.elapsedMilliseconds, 0)
            return make(
                event, display: "进入 \(duration)ms", copy: "phase=\(duration)ms", duration: duration, isLatency: true)
        }
    }
    private static func make(
        _ event: PlaybackDetailPerformanceEventRecord, display: String, copy: String, duration: Int?, isLatency: Bool
    ) -> Presentation {
        Presentation(
            displayText: display, copyText: copy, durationMilliseconds: duration, milestone: event.milestone,
            isLatency: isLatency)
    }
    private static func backToVisibleMilliseconds(from detail: String?) -> Int? {
        guard let value = detail?.split(separator: " ").first(where: { $0.hasPrefix("backToVisible=") }) else {
            return nil
        }
        return Int(value.dropFirst("backToVisible=".count).dropLast(2))
    }
}

extension PlaybackDetailPerformanceSnapshot {
    fileprivate var navigationExperimentSummary: String {
        navigationExperimentGroupTitle.map { "\($0) · 总计 \(durationMilliseconds)ms" } ?? "总计 \(durationMilliseconds)ms"
    }
    fileprivate var navigationExperimentGroupTitle: String? {
        guard let detail = events.first(where: { $0.milestone == .navigationRequested })?.detail,
            let group = detail.split(separator: " ").first(where: { $0.hasPrefix("group=") })
        else { return nil }
        switch group.dropFirst("group=".count) {
        case "baseline": return "基线"
        case "experiment": return "实验组"
        case "formal": return "正式策略"
        case "custom": return "自定义"
        default: return nil
        }
    }
}

extension PlaybackDetailPerformanceMilestone {
    fileprivate var isNavigationReportMilestone: Bool {
        switch self {
        case .initialContentAppeared, .initialContentRemoved, .fullscreenTransitionStarted, .fullscreenLayoutUpdated:
            false
        default: true
        }
    }
    fileprivate var navigationReportTitle: String {
        switch self {
        case .navigationRequested: "请求进入"
        case .viewControllerLoaded: "控制器加载"
        case .pageAppeared: "页面出现"
        case .viewControllerAppeared: "转场完成"
        case .initialContentAppeared: "占位内容"
        case .loadedContentAppeared: "详情内容"
        case .initialContentRemoved: "移除占位"
        case .playerAttached: "播放器挂载"
        case .firstFramePresented: "视频首帧"
        case .navigationBackRequested: "请求返回"
        case .returnedPageVisible: "上页可见"
        case .backgroundRenderFreezeReleased: "恢复后台页"
        case .fullscreenTransitionStarted: "全屏开始"
        case .fullscreenLayoutUpdated: "全屏布局"
        case .pageDisappeared: "页面消失"
        }
    }
    fileprivate var navigationSlowThresholdMilliseconds: Int {
        switch self {
        case .viewControllerLoaded, .pageAppeared, .loadedContentAppeared: 120
        case .viewControllerAppeared, .returnedPageVisible, .backgroundRenderFreezeReleased, .pageDisappeared: 750
        case .playerAttached: 1_200
        case .firstFramePresented: 2_000
        default: .max
        }
    }
}

struct MineMainThreadHangDiagnosticsView: View {
    let libraryStore: LibraryStore
    @ObservedObject private var store = MainThreadHangDiagnosticsStore.shared
    @State private var copiedReport = false

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm:ss"
        return formatter
    }()

    var body: some View {
        Form {
            Section("运行状态") {
                LabeledContent("MetricKit 订阅", value: store.isSubscribed ? "已启用" : "未启用")
                LabeledContent("最近投递", value: store.lastDeliveryAt.map(Self.dateFormatter.string(from:)) ?? "暂无")
                LabeledContent(
                    "卡顿 / 崩溃 / CPU / 磁盘",
                    value: "\(store.hangCount) / \(store.crashCount) / \(store.cpuExceptionCount) / \(store.diskWriteExceptionCount)")
                LabeledContent(
                    "最长卡顿耗时",
                    value: store.worstHangMilliseconds.map { "\($0) ms" } ?? "-")
            }
            Section("操作") {
                Button {
                    UIPasteboard.general.string = store.formattedExportReport()
                    copiedReport = true
                } label: {
                    Label(copiedReport ? "已复制脱敏诊断报告" : "复制脱敏诊断报告", systemImage: copiedReport ? "checkmark" : "doc.on.doc")
                }
                Button(role: .destructive) {
                    store.clearAll()
                    copiedReport = false
                } label: {
                    Label("清空本地诊断记录", systemImage: "trash")
                }.disabled(store.records.isEmpty)
            }
            Section("最近记录 (\(store.records.count))") {
                if store.records.isEmpty {
                    Text("暂未收到系统级主线程卡顿或异常投递。MetricKit 会在真机触发卡顿/异常后的下一次系统汇总窗口自动写入。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(store.records) { record in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text(record.kind.title).font(.subheadline.weight(.semibold))
                                if let ms = record.durationMilliseconds {
                                    Text("\(ms) ms").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(Self.dateFormatter.string(from: record.recordedAt))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Text("v\(record.appVersion) (\(record.buildNumber)) · \(record.osVersion)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(record.summary)
                                .font(.footnote)
                                .fixedSize(horizontal: false, vertical: true)
                            if !record.callStackPreview.isEmpty {
                                DisclosureGroup("调用栈摘要") {
                                    Text(record.callStackPreview)
                                        .font(.system(.caption2, design: .monospaced))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.top, 4)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            Section {
                Text("仅保存在本地 Caches 目录，最多保留最近 30 条（256 KB 上限），已自动脱敏链接、Cookie 与鉴权字段。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .mineSettingsFormChrome(title: "主线程卡顿与崩溃诊断", tint: libraryStore.appTintColor)
        .onAppear { store.loadFromDiskIfNeededAsync() }
    }
}

struct MineStartupAccelerationDiagnosticsView: View {
    let libraryStore: LibraryStore
    @ObservedObject private var perfStore = PlayerPerformanceStore.shared
    @State private var standby = StartupStandbyStats()
    @State private var snapshots: [SWRSnapshotCounter] = []
    @State private var copiedReport = false
    @State private var didResetMetrics = false

    private var reportableSessions: [PlayerPerformanceSession] {
        perfStore.sessions.filter(PlayerPerformanceCopyTextFormatter.isReportableSession)
    }

    private var stageStats: [StartupStagePercentileStats] {
        StartupAccelerationReportBuilder.stageSummaries(from: reportableSessions)
    }

    private var slowSessions: [PlayerPerformanceSession] {
        StartupAccelerationReportBuilder.slowestSessions(from: reportableSessions, limit: 5)
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
    }

    private var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
    }

    var body: some View {
        Form {
            Section("瓶颈判断") {
                Text(StartupAccelerationReportBuilder.bottleneckHint(stages: stageStats, standby: standby))
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("操作") {
                Button {
                    UIPasteboard.general.string = StartupAccelerationReportBuilder.formattedReport(
                        stages: stageStats, standby: standby, snapshots: snapshots, slowSessions: slowSessions,
                        appVersion: appVersion, buildNumber: buildNumber)
                    copiedReport = true
                    didResetMetrics = false
                } label: {
                    Label(
                        copiedReport ? "已复制脱敏汇总报告" : "复制汇总报告",
                        systemImage: copiedReport ? "checkmark" : "doc.on.doc")
                }
                Button {
                    reloadCounters()
                    copiedReport = false
                    didResetMetrics = false
                } label: {
                    Label("刷新统计", systemImage: "arrow.clockwise")
                }
                Button(role: .destructive) {
                    StartupAccelerationMetricsStore.shared.reset()
                    perfStore.clear()
                    reloadCounters()
                    copiedReport = false
                    didResetMetrics = true
                } label: {
                    Label(
                        didResetMetrics ? "已重置全部统计" : "重置全部统计与历史样本",
                        systemImage: didResetMetrics ? "checkmark" : "trash")
                }
            }
            Section("起播各阶段耗时（最近 \(reportableSessions.count) 个视频）") {
                ForEach(stageStats) { stage in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(stage.title).font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("n=\(stage.sampleCount)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 12) {
                            Text("P50 \(msText(stage.p50Milliseconds))")
                            Text("P90 \(msText(stage.p90Milliseconds))")
                            Text("平均 \(msText(stage.averageMilliseconds))")
                            Text("最慢 \(msText(stage.maxMilliseconds))")
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
            Section("预解码池（VideoPlaybackStandbyPool）") {
                LabeledContent("命中率", value: standby.hitRatePercent.map { "\($0)%" } ?? "-")
                LabeledContent("命中 / 尝试", value: "\(standby.hit) / \(standby.totalConsumeAttempts)")
                LabeledContent(
                    "未命中（空 / 过期 / 不匹配）",
                    value: "\(standby.missEmpty) / \(standby.missExpired) / \(standby.missMismatch)")
                LabeledContent(
                    "启动 / 驱逐 / 策略跳过",
                    value: "\(standby.prewarmStarted) / \(standby.evicted) / \(standby.rejectedByPolicy)")
            }
            Section("SWR 本地磁盘快照命中率（本次启动）") {
                ForEach(snapshots) { item in
                    LabeledContent(
                        item.surface.title,
                        value: "\(item.hitRatePercent.map { "\($0)%" } ?? "-")  (\(item.hit)/\(item.miss)/\(item.expired))")
                }
                Text("括号内依次为：命中 / 未命中 / 过期。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !slowSessions.isEmpty {
                Section("最慢 \(slowSessions.count) 次起播") {
                    ForEach(slowSessions) { session in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(session.title ?? session.id)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Text(
                                "总首帧 \(msText(session.firstFrameTotalMilliseconds)) · PlayURL \(msText(session.playURLMilliseconds)) · Prepare \(msText(session.prepareMilliseconds)) · 播放器首帧 \(msText(session.firstFramePlayerMilliseconds))"
                            )
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .mineSettingsFormChrome(title: "起播耗时与命中率汇总", tint: libraryStore.appTintColor)
        .onAppear {
            perfStore.beginLiveUIObservation()
            didResetMetrics = false
            reloadCounters()
        }
        .onDisappear { perfStore.endLiveUIObservation() }
    }

    private func reloadCounters() {
        standby = StartupAccelerationMetricsStore.shared.standbySnapshot()
        snapshots = StartupAccelerationMetricsStore.shared.snapshotCounters()
    }

    private func msText(_ value: Int?) -> String {
        value.map { "\($0)ms" } ?? "-"
    }
}

struct MineStabilityDiagnosticsView: View {
    let libraryStore: LibraryStore
    @State private var monitoringEnabled = StabilityDiagnosticsCoordinator.shared.isMonitoringEnabled
    @State private var snapshot = StabilityDiagnosticsCoordinator.shared.liveSnapshot(samplingNow: true)
    @State private var exportFileURL: URL?
    @State private var copiedReport = false
    @State private var didClearHistory = false

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm:ss"
        return formatter
    }()

    var body: some View {
        Form {
            Section("监控开关") {
                MineSettingsToggle(
                    "后台静默监控",
                    info: "默认关闭。开启后仅在前台每 10 秒采集轻量物理内存水位与脱敏操作轨迹，用于下次启动自动归因闪退或 OOM；关闭时不定时采样、不写入本地会话文件。",
                    isOn: Binding(
                        get: { monitoringEnabled },
                        set: { enabled in
                            monitoringEnabled = enabled
                            StabilityDiagnosticsCoordinator.shared.setMonitoringEnabled(enabled)
                            copiedReport = false
                            didClearHistory = false
                            reloadSnapshot()
                        })
                )
                .accessibilityIdentifier("mine.diagnostics.stabilityMonitoringToggle")
            }

            Section("操作") {
                Button {
                    reloadSnapshot()
                    UIPasteboard.general.string = StabilityDiagnosticsReportFormatter.formattedTextReport(
                        snapshot: snapshot)
                    Haptics.success()
                    copiedReport = true
                    didClearHistory = false
                } label: {
                    Label(
                        copiedReport ? "已复制脱敏诊断报告" : "复制诊断报告",
                        systemImage: copiedReport ? "checkmark" : "doc.on.doc")
                }
                if let exportFileURL {
                    ShareLink(item: exportFileURL, preview: SharePreview(exportFileURL.lastPathComponent)) {
                        Label("导出诊断文件 (.txt)", systemImage: "square.and.arrow.up")
                    }
                }
                Button {
                    reloadSnapshot()
                    copiedReport = false
                    didClearHistory = false
                } label: {
                    Label("刷新实时水位", systemImage: "arrow.clockwise")
                }
                Button(role: .destructive) {
                    StabilityDiagnosticsCoordinator.shared.clearHistory()
                    reloadSnapshot()
                    copiedReport = false
                    didClearHistory = true
                } label: {
                    Label(
                        didClearHistory ? "已清空异常退出记录" : "清空异常退出记录",
                        systemImage: didClearHistory ? "checkmark" : "trash")
                }
                .disabled(snapshot.history.isEmpty)
            }

            Section("当前会话实时状态") {
                LabeledContent("后台静默监控", value: snapshot.isMonitoringEnabled ? "已开启" : "已关闭")
                LabeledContent("应用版本", value: "v\(snapshot.appVersion) (\(snapshot.buildNumber))")
                LabeledContent("设备与系统", value: "\(snapshot.deviceModel) · iOS \(snapshot.osVersion)")
                LabeledContent("屏幕形态", value: snapshot.displayMode)
                LabeledContent("当前页面", value: snapshot.activeRoute)
                LabeledContent("本轮已运行", value: snapshot.isMonitoringEnabled ? formatUptime(snapshot.uptimeSeconds) : "未开启")
                LabeledContent(
                    "物理内存 / 峰值",
                    value: "\(formatMB(snapshot.currentFootprintMB)) / \(formatMB(snapshot.peakFootprintMB))")
                LabeledContent(
                    "剩余可用 / 最低",
                    value: "\(formatMB(snapshot.currentAvailableMB)) / \(formatMB(snapshot.minAvailableMB))")
                LabeledContent("内存告警次数", value: snapshot.isMonitoringEnabled ? "\(snapshot.memoryWarningCount)" : "-")
                LabeledContent(
                    "发热 / 低电量",
                    value: "\(snapshot.thermalState) / \(snapshot.lowPowerMode ? "低电量" : "正常")")
            }

            if !snapshot.recentMemoryTrend.isEmpty {
                Section("本轮内存趋势（每 10 秒采样）") {
                    ForEach(Array(snapshot.recentMemoryTrend.suffix(12).reversed().enumerated()), id: \.offset) {
                        _, point in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("+\(formatUptime(point.uptimeSeconds))")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                Spacer()
                                Text("占用 \(formatMB(point.footprintMB)) · 剩余 \(formatMB(point.availableMB))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Text("\(point.displayMode) · \(point.activeRoute)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(.vertical, 1)
                    }
                }
            }

            Section("历史前台异常退出记录 (\(snapshot.history.count))") {
                if snapshot.history.isEmpty {
                    Text(
                        snapshot.isMonitoringEnabled
                            ? "暂无前台异常退出记录。仅在前台使用中意外闪退或被系统 Jetsam 强杀后，于下次启动自动归档；正常退后台、强杀重启或版本升级不计入。"
                            : "暂无前台异常退出记录。如需排查偶发闪退，请先开启上方「后台静默监控」后再正常使用。"
                    )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(snapshot.history) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text(item.classification.shortTag)
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        item.classification == .probableForegroundOOM
                                            ? Color.orange.opacity(0.18) : Color.red.opacity(0.15),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(
                                        item.classification == .probableForegroundOOM ? Color.orange : Color.red)
                                Text(item.classification.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                            }
                            Text(
                                "v\(item.appVersion) (\(item.buildNumber)) · 存活 \(formatUptime(item.uptimeSeconds)) · 最后心跳 \(Self.dateFormatter.string(from: item.lastHeartbeatAt))"
                            )
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            Text(
                                "峰值 \(formatMB(item.peakFootprintMB)) · 末次 \(formatMB(item.lastFootprintMB)) · 最低剩余 \(formatMB(item.minAvailableMB)) · 告警 \(item.memoryWarningCount) 次 · 发热 \(item.lastThermalState)"
                            )
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            Text("末次形态：\(item.lastDisplayMode) · 末次页面：\(item.lastActiveRoute)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if !item.memoryTrend.isEmpty || !item.breadcrumbs.isEmpty {
                                DisclosureGroup("闪退前趋势与轨迹") {
                                    VStack(alignment: .leading, spacing: 4) {
                                        if !item.memoryTrend.isEmpty {
                                            Text(
                                                "内存趋势："
                                                    + item.memoryTrend.suffix(8).map {
                                                        "+\(formatUptime($0.uptimeSeconds)) \(Int($0.footprintMB.rounded()))M(剩\(Int($0.availableMB.rounded()))M)"
                                                    }.joined(separator: " → ")
                                            )
                                            .font(.system(.caption2, design: .monospaced))
                                            .textSelection(.enabled)
                                        }
                                        if !item.breadcrumbs.isEmpty {
                                            ForEach(item.breadcrumbs.suffix(10)) { crumb in
                                                Text(
                                                    "· +\(formatUptime(crumb.uptimeSeconds)) [\(crumb.category)] \(crumb.message)"
                                                )
                                                .font(.system(.caption2, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                                .textSelection(.enabled)
                                            }
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.top, 4)
                                }
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }

            Section {
                Text(
                    "仅在前台每 10 秒记录轻量内存水位与脱敏操作轨迹，不接入底层信号拦截器，不影响系统 .ips 崩溃日志与 MetricKit 收集，也不记录账号、Cookie、Token 或播放链接。导出的 .txt 文件含可读摘要与原始历史 JSON。"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .mineSettingsFormChrome(title: "闪退与内存水位诊断", tint: libraryStore.appTintColor)
        .onAppear {
            monitoringEnabled = StabilityDiagnosticsCoordinator.shared.isMonitoringEnabled
            copiedReport = false
            didClearHistory = false
            reloadSnapshot()
        }
    }

    private func reloadSnapshot() {
        monitoringEnabled = StabilityDiagnosticsCoordinator.shared.isMonitoringEnabled
        snapshot = StabilityDiagnosticsCoordinator.shared.liveSnapshot(samplingNow: true)
        exportFileURL = StabilityDiagnosticsCoordinator.shared.exportDiagnosticFileURL()
    }

    private func formatMB(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "-" }
        return String(format: "%.1f MB", value)
    }

    private func formatUptime(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let mins = clamped / 60
        let secs = clamped % 60
        if mins >= 60 {
            return String(format: "%dh%02dm%02ds", mins / 60, mins % 60, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }
}
