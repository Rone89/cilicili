import Combine
import Foundation
import QuartzCore
import SwiftUI
import UIKit
import os

nonisolated enum PerformanceAcceptanceCheckStatus: String, Sendable {
    case pass = "PASS"
    case warn = "WARN"
    case fail = "FAIL"
    case skipped = "SKIP"
    var badgeText: String { "[\(rawValue)]" }
    var systemImage: String {
        switch self {
        case .pass: "checkmark.circle.fill"
        case .warn: "exclamationmark.triangle.fill"
        case .fail: "xmark.octagon.fill"
        case .skipped: "minus.circle.fill"
        }
    }
}

nonisolated struct PerformanceAcceptanceMetric: Equatable, Sendable { let key, value: String }

nonisolated struct PerformanceAcceptanceCheckResult: Identifiable, Equatable, Sendable {
    let id, category, title: String
    let status: PerformanceAcceptanceCheckStatus
    let elapsedMilliseconds: Double
    let summary: String
    let metrics: [PerformanceAcceptanceMetric]
}

nonisolated struct PerformanceAcceptanceScrollSample: Equatable, Sendable {
    let durationSeconds: Double
    let frameCount: Int
    let averageFPS, averageFrameMilliseconds, p95FrameMilliseconds, maxFrameMilliseconds: Double
    let hitchCount, maxScreenFPS: Int
}

nonisolated struct PerformanceAcceptanceLogSummary: Equatable, Sendable {
    let fileExists: Bool
    let fileSizeKilobytes: Double
    let inspectedLineCount, hitchEventCount, api400Count, webpageHedgeTotalCount: Int
    let webpageHedgeBeforeStartCancelCount: Int
    let recentFirstFrameLines: [String]
}

nonisolated struct PerformanceAcceptanceReport: Equatable, Sendable {
    let generatedAt: Date
    let appVersion, buildNumber, deviceModel, osVersion, networkClass, thermalState: String
    let isLowPowerMode, force120HzEnabled, performanceOverlayEnabled, remoteImageDiagnosticsEnabled, isLoggedIn: Bool
    let totalElapsedMilliseconds: Double
    let checks: [PerformanceAcceptanceCheckResult]
    let startupBaselineLines: [String]
    let playerLogSummary: PerformanceAcceptanceLogSummary
    var passCount: Int { checks.filter { $0.status == .pass }.count }
    var warnCount: Int { checks.filter { $0.status == .warn }.count }
    var failCount: Int { checks.filter { $0.status == .fail }.count }
    var skippedCount: Int { checks.filter { $0.status == .skipped }.count }
    func formattedMarkdownReport() -> String {
        var lines = [
            "# cilicili 真机性能验收报告", "",
            "- 生成时间：\(PlayerDiagnosticsTimestampFormatter.iso8601UTCString(for: generatedAt))",
            "- 应用版本：\(appVersion) (\(buildNumber))", "- 设备环境：\(deviceModel) / iOS \(osVersion)",
            "- 运行状态：网络=\(networkClass) · 温控=\(thermalState) · 低电量=\(isLowPowerMode ? "开" : "关") · 登录=\(isLoggedIn ? "已登录" : "游客")",
            "- 诊断开关：120Hz滚动=\(force120HzEnabled ? "开" : "关") · 播放性能浮层=\(performanceOverlayEnabled ? "开" : "关") · 图片诊断=\(remoteImageDiagnosticsEnabled ? "开" : "关")",
            "- 验收汇总：PASS \(passCount) / WARN \(warnCount) / FAIL \(failCount) / SKIP \(skippedCount) · 总耗时 \(Self.formatMs(totalElapsedMilliseconds))",
            "", "## 自动化检查项",
        ]
        for (index, check) in checks.enumerated() {
            lines.append(
                "\(index + 1). \(check.status.badgeText) **\(check.title)**（\(check.category) · \(Self.formatMs(check.elapsedMilliseconds))）：\(check.summary)"
            )
            if !check.metrics.isEmpty {
                lines.append("   - \(check.metrics.map { "\($0.key)=\($0.value)" }.joined(separator: " | "))")
            }
        }
        lines += ["", "## 冷启历史基线（最近启动）"]
        lines += startupBaselineLines.isEmpty ? ["- 暂无冷启基线记录"] : startupBaselineLines.map { "- \($0)" }
        lines += ["", "## 播放器日志脱敏摘要（尾部采样）"]
        if playerLogSummary.fileExists {
            lines.append(
                "- 日志大小：\(String(format: "%.1f KB", playerLogSummary.fileSizeKilobytes))（采样尾部 \(playerLogSummary.inspectedLineCount) 行）"
            )
            lines.append(
                "- 异常计数：hdrPlaybackHitch=\(playerLogSummary.hitchEventCount) · api-400=\(playerLogSummary.api400Count) · webpageHedge(beforeStartCancel/total)=\(playerLogSummary.webpageHedgeBeforeStartCancelCount)/\(playerLogSummary.webpageHedgeTotalCount)"
            )
            lines +=
                playerLogSummary.recentFirstFrameLines.isEmpty
                ? ["- 最近首帧样本：暂无"] : playerLogSummary.recentFirstFrameLines.map { "- 首帧样本：\($0)" }
        } else {
            lines.append("- 尚未生成 player-diagnostics.log")
        }
        return lines.joined(separator: "\n")
    }
    static func formatMs(_ ms: Double) -> String {
        if ms >= 1_000 { return String(format: "%.2fs", ms / 1_000) }
        return String(format: ms >= 10 ? "%.1fms" : "%.2fms", ms)
    }
}

nonisolated enum PerformanceAcceptancePlayerLogAnalyzer {
    private static let emptySummary = PerformanceAcceptanceLogSummary(
        fileExists: false, fileSizeKilobytes: 0, inspectedLineCount: 0, hitchEventCount: 0, api400Count: 0,
        webpageHedgeTotalCount: 0, webpageHedgeBeforeStartCancelCount: 0, recentFirstFrameLines: [])
    private static let allowedPrefixes = [
        "detail=", "playurl=", "playURLMs=", "prepare=", "prepareMs=", "firstFrame=", "firstFrameMs=", "elapsed=",
        "elapsedMs=", "renditions=", "renditionsMs=", "resume=", "time=", "q=", "targetQ=", "quality=", "codec=",
        "cdn=", "network=", "net=", "source=", "stage=", "range=", "fps=", "p95Ms=", "hitches=", "reuse=", "proto=",
    ]
    static func analyzeTail(fileURL: URL, maxTailBytes: Int = 256 * 1024, maxLines: Int = 300)
        -> PerformanceAcceptanceLogSummary
    {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
            let sizeNumber = attrs[.size] as? NSNumber
        else { return emptySummary }
        let totalBytes = sizeNumber.intValue
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return PerformanceAcceptanceLogSummary(
                fileExists: true, fileSizeKilobytes: Double(totalBytes) / 1024.0, inspectedLineCount: 0,
                hitchEventCount: 0, api400Count: 0, webpageHedgeTotalCount: 0, webpageHedgeBeforeStartCancelCount: 0,
                recentFirstFrameLines: [])
        }
        defer { try? handle.close() }
        let readOffset = max(0, totalBytes - maxTailBytes)
        if readOffset > 0 { try? handle.seek(toOffset: UInt64(readOffset)) }
        let tailData = (try? handle.readToEnd()) ?? Data()
        var rawLines = String(decoding: tailData, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
        if readOffset > 0, !rawLines.isEmpty { rawLines.removeFirst() }
        return analyze(lines: Array(rawLines.suffix(maxLines)), fileSizeBytes: totalBytes)
    }
    static func analyze(lines: [String], fileSizeBytes: Int) -> PerformanceAcceptanceLogSummary {
        var hitchCount = 0
        var api400Count = 0
        var hedgeTotal = 0
        var hedgeBeforeStartCancel = 0
        var firstFrameSamples: [String] = []
        for line in lines {
            if line.contains("hdrPlaybackHitch") { hitchCount += 1 }
            if line.contains("reason=api-400") { api400Count += 1 }
            if line.contains("piliPlusWebpageHedge") || line.contains("webpageHedge") {
                hedgeTotal += 1
                if line.contains("beforeStart") { hedgeBeforeStartCancel += 1 }
            }
            if line.contains("[首帧]") || line.contains("firstFrameMs=") || line.contains("firstFrame=") {
                let scrubbed = scrubLine(line)
                if !scrubbed.isEmpty { firstFrameSamples.append(scrubbed) }
            }
        }
        return PerformanceAcceptanceLogSummary(
            fileExists: true, fileSizeKilobytes: Double(fileSizeBytes) / 1024.0, inspectedLineCount: lines.count,
            hitchEventCount: hitchCount, api400Count: api400Count, webpageHedgeTotalCount: hedgeTotal,
            webpageHedgeBeforeStartCancelCount: hedgeBeforeStartCancel,
            recentFirstFrameLines: Array(firstFrameSamples.suffix(5)))
    }
    private static func scrubLine(_ line: String) -> String {
        let tokens = line.split(separator: " ")
        var kept: [String] = []
        if let first = tokens.first, first.hasPrefix("20") { kept.append(String(first)) }
        for token in tokens {
            let text = String(token)
            if allowedPrefixes.contains(where: { text.hasPrefix($0) }) { kept.append(text) }
        }
        return kept.count > 1 ? kept.joined(separator: " ") : ""
    }
}

@MainActor final class PerformanceAcceptanceScrollBenchmarkController: ObservableObject {
    weak var scrollView: UIScrollView?
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var intervals: [Double] = []
    private var targetSeconds: CFTimeInterval = 1.0 / 60.0
    private var scrollOffsetY: CGFloat = 0
    private var scrollDirection: CGFloat = 1
    private var scrollMaxOffset: CGFloat = 0
    private let scrollVelocityPointsPerSecond: CGFloat = 1_120
    func run(durationSeconds: Double = 2.0) async -> PerformanceAcceptanceScrollSample? {
        guard let scrollView else { return nil }
        intervals.removeAll(keepingCapacity: true)
        lastTimestamp = nil
        let maxScreenFPS = max(scrollView.window?.screen.maximumFramesPerSecond ?? 60, 60)
        targetSeconds = 1.0 / Double(maxScreenFPS)
        scrollMaxOffset = max(scrollView.contentSize.height - scrollView.bounds.height, 0)
        scrollOffsetY = 0
        scrollDirection = 1
        scrollView.setContentOffset(.zero, animated: false)
        let link = CADisplayLink(target: self, selector: #selector(handleDisplayLink(_:)))
        let maxFPSFloat = Float(maxScreenFPS)
        link.preferredFrameRateRange = CAFrameRateRange(
            minimum: min(60, maxFPSFloat), maximum: maxFPSFloat, preferred: maxFPSFloat)
        link.add(to: .main, forMode: .common)
        displayLink = link
        defer {
            displayLink?.invalidate()
            displayLink = nil
            scrollView.setContentOffset(.zero, animated: false)
        }
        let start = CACurrentMediaTime()
        try? await Task.sleep(nanoseconds: UInt64(max(durationSeconds, 0.2) * 1_000_000_000))
        let elapsed = max(CACurrentMediaTime() - start, 0.001)
        let sorted = intervals.sorted()
        let count = sorted.count
        let avgMs = count > 0 ? (sorted.reduce(0, +) / Double(count)) * 1_000 : 0
        let p95Ms = count > 0 ? sorted[min(count - 1, Int(Double(count) * 0.95))] * 1_000 : 0
        let maxMs = (sorted.last ?? 0) * 1_000
        let hitchThreshold = max(targetSeconds * 2.1, 0.018)
        return PerformanceAcceptanceScrollSample(
            durationSeconds: elapsed, frameCount: count, averageFPS: Double(count) / elapsed,
            averageFrameMilliseconds: avgMs, p95FrameMilliseconds: p95Ms, maxFrameMilliseconds: maxMs,
            hitchCount: sorted.filter { $0 > hitchThreshold }.count, maxScreenFPS: maxScreenFPS)
    }
    @objc private func handleDisplayLink(_ link: CADisplayLink) {
        let now = link.timestamp
        targetSeconds = max(link.targetTimestamp - link.timestamp, 0.001)
        var stepDelta: CFTimeInterval = targetSeconds
        if let lastTimestamp {
            let delta = now - lastTimestamp
            if delta > 0, delta < 0.5 {
                intervals.append(delta)
                stepDelta = delta
            }
        }
        lastTimestamp = now
        guard let scrollView, scrollMaxOffset > 20 else { return }
        scrollOffsetY += scrollDirection * scrollVelocityPointsPerSecond * CGFloat(stepDelta)
        if scrollOffsetY >= scrollMaxOffset {
            scrollOffsetY = scrollMaxOffset
            scrollDirection = -1
        } else if scrollOffsetY <= 0 {
            scrollOffsetY = 0
            scrollDirection = 1
        }
        scrollView.contentOffset = CGPoint(x: 0, y: scrollOffsetY)
    }
}

@MainActor final class PerformanceAcceptanceSelfTestRunner: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var currentStepTitle: String = ""
    @Published private(set) var completedSteps: Int = 0
    @Published private(set) var totalSteps: Int = 13
    @Published private(set) var checks: [PerformanceAcceptanceCheckResult] = []
    @Published private(set) var report: PerformanceAcceptanceReport?
    private var runTask: Task<Void, Never>?
    func start(
        api: BiliAPIClient, libraryStore: LibraryStore, sessionStore: SessionStore,
        scrollBenchmark: PerformanceAcceptanceScrollBenchmarkController
    ) {
        guard !isRunning else { return }
        isRunning = true
        checks = []
        report = nil
        completedSteps = 0
        totalSteps = 13
        currentStepTitle = "准备运行自测..."
        runTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let startedAt = CACurrentMediaTime()
            var collected: [PerformanceAcceptanceCheckResult] = []
            @MainActor func runStep(_ title: String, _ work: () async -> PerformanceAcceptanceCheckResult) async -> Bool
            {
                self.currentStepTitle = title
                collected.append(await work())
                self.checks = collected
                self.completedSteps = collected.count
                if Task.isCancelled {
                    self.finishCancelled()
                    return false
                }
                return true
            }
            guard await runStep("1/13 检测冷启写盘与播放进度懒解码", { Self.runLibraryColdStartCheck() }),
                await runStep("2/13 检测全局与动态设置快照隔离", { await Self.runRuntimeSnapshotIsolationCheck() }),
                await runStep("3/13 运行动态流模型缓存与瀑布流排布基准", { Self.runDynamicCellStoreBenchmark() }),
                await runStep("4/13 运行图片显示缓存与日期格式化基准", { await Self.runImageCacheAndFormatterBenchmark() }),
                await runStep("5/13 校验卡顿探针门控与闲置状态", { Self.runHitchMonitorGateCheck(libraryStore: libraryStore) })
            else { return }
            self.currentStepTitle = "6/13 实测首页推荐与动态首屏耗时"
            let (feedCheck, sampleAID, sampleCoverURL) = await Self.runLiveFeedsCheck(
                api: api, isLoggedIn: sessionStore.isLoggedIn)
            collected.append(feedCheck)
            self.checks = collected
            self.completedSteps = collected.count
            if Task.isCancelled {
                self.finishCancelled()
                return
            }
            guard
                await runStep(
                    "7/13 实测评论首屏与第 2 页分页耗时", { await Self.runLiveCommentsCheck(api: api, sampleAID: sampleAID) }),
                await runStep(
                    "8/13 运行 2 秒真机高刷滚动帧率采样", { await Self.runScrollFPSCheck(scrollBenchmark: scrollBenchmark) }),
                await runStep(
                    "9/13 实测 CDN .webp 缩略图降流量与预取对齐",
                    { await Self.runCDNThumbnailSavingsCheck(sampleCoverURLString: sampleCoverURL) }),
                await runStep(
                    "10/13 实测冷启预热交接与首帧后视频优先错峰策略",
                    { await Self.runLoadingAccelerationCheck(api: api, libraryStore: libraryStore) }),
                await runStep(
                    "11/13 校验首页冷启快照秒开与防跳动胶囊",
                    { await Self.runHomeColdStartSnapshotCheck(libraryStore: libraryStore, sessionStore: sessionStore) }
                ),
                await runStep(
                    "12/13 校验 CDN 防 PCDN / Akamai 签名与吞吐测速",
                    { await Self.runCDNRoutingAndThroughputCheck(api: api, libraryStore: libraryStore) }),
                await runStep(
                    "13/13 校验默认解码顺序与 AV1 硬解门控", { Self.runVideoCodecDefaultAndAV1GateCheck(libraryStore: libraryStore) }
                )
            else { return }
            self.currentStepTitle = "汇总冷启历史与播放器日志..."
            let startupLines = Self.formatStartupBaselineLines()
            let logSummary = await Task.detached(priority: .utility) {
                guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
                    return PerformanceAcceptanceLogSummary(
                        fileExists: false, fileSizeKilobytes: 0, inspectedLineCount: 0, hitchEventCount: 0,
                        api400Count: 0, webpageHedgeTotalCount: 0, webpageHedgeBeforeStartCancelCount: 0,
                        recentFirstFrameLines: [])
                }
                return PerformanceAcceptancePlayerLogAnalyzer.analyzeTail(
                    fileURL: dir.appendingPathComponent("player-diagnostics.log"))
            }.value
            let env = PlaybackEnvironment.current
            let bundle = Bundle.main
            let appVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
            let buildNumber = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
            self.report = PerformanceAcceptanceReport(
                generatedAt: Date(), appVersion: appVersion, buildNumber: buildNumber,
                deviceModel: Self.hardwareModelIdentifier(), osVersion: UIDevice.current.systemVersion,
                networkClass: Self.networkLabel(env.networkClass),
                thermalState: Self.thermalLabel(ProcessInfo.processInfo.thermalState),
                isLowPowerMode: env.isLowPowerModeEnabled, force120HzEnabled: libraryStore.force120HzScrollingEnabled,
                performanceOverlayEnabled: libraryStore.playerPerformanceOverlayEnabled,
                remoteImageDiagnosticsEnabled: libraryStore.remoteImageDiagnosticsEnabled,
                isLoggedIn: sessionStore.isLoggedIn,
                totalElapsedMilliseconds: (CACurrentMediaTime() - startedAt) * 1_000, checks: collected,
                startupBaselineLines: startupLines, playerLogSummary: logSummary)
            self.currentStepTitle = "自测完成"
            self.isRunning = false
            self.runTask = nil
        }
    }
    func cancel() {
        runTask?.cancel()
        runTask = nil
        finishCancelled()
    }
    private func finishCancelled() {
        isRunning = false
        currentStepTitle = "已取消"
    }
    private nonisolated static func boolText(_ value: Bool) -> String { value ? "true" : "false" }
    private nonisolated static func makeCheck(
        _ id: String, _ category: String, _ title: String, status: PerformanceAcceptanceCheckStatus,
        started: CFTimeInterval, summary: String, metrics: [(String, String)] = []
    ) -> PerformanceAcceptanceCheckResult {
        PerformanceAcceptanceCheckResult(
            id: id, category: category, title: title, status: status,
            elapsedMilliseconds: started > 0 ? (CACurrentMediaTime() - started) * 1_000 : 0, summary: summary,
            metrics: metrics.map { PerformanceAcceptanceMetric(key: $0.0, value: $0.1) })
    }
    static func runLibraryColdStartCheck() -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        let suiteName = "cc.bili.selfTest.coldStart.\(UUID().uuidString)"
        guard let defaults = AcceptanceWriteTrackingUserDefaults(suiteName: suiteName) else {
            return makeCheck(
                "storage_cold_start", "冷启存储", "LibraryStore 冷启零写盘与懒解码", status: .fail, started: 0,
                summary: "无法创建临时 UserDefaults suite")
        }
        defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }
        defaults.removePersistentDomain(forName: suiteName)
        _ = LibraryStore(userDefaults: defaults)
        var seeded: [String: StoredPlaybackProgress] = [:]
        for idx in 0..<60 {
            let bvid = String(format: "BV1selfTest%02d", idx)
            seeded[bvid] = StoredPlaybackProgress(
                bvid: bvid, cid: 1000 + idx, playbackTime: 120 + Double(idx), playbackDuration: 600, updatedAt: Date())
        }
        if let data = try? JSONEncoder().encode(seeded) {
            defaults.set(data, forKey: "cc.bili.playback.progressByBVID.v1")
        }
        defaults.resetCounters()
        let initStart = CACurrentMediaTime()
        let coldStore = LibraryStore(userDefaults: defaults)
        let initMs = (CACurrentMediaTime() - initStart) * 1_000
        let writes = defaults.writeCount
        let removes = defaults.removeCount
        let decodedOnInit = coldStore.hasDecodedPlaybackProgress
        let probeVideo = VideoItem(
            bvid: "BV1selfTest00", aid: 1000, title: "Probe", pic: nil, desc: nil, duration: 600, pubdate: nil,
            owner: nil, stat: nil, cid: 1000, pages: nil, dimension: nil)
        let lazyStart = CACurrentMediaTime()
        let resume = coldStore.localPlaybackResumeTime(for: probeVideo, cid: 1000, duration: 600)
        let lazyMs = (CACurrentMediaTime() - lazyStart) * 1_000
        let passed =
            writes == 0 && removes == 0 && !decodedOnInit && coldStore.hasDecodedPlaybackProgress && resume == 120
        return makeCheck(
            "storage_cold_start", "冷启存储", "LibraryStore 冷启零写盘与懒解码", status: passed ? .pass : .fail, started: started,
            summary: passed
                ? "二次冷启 0 写盘 0 删键，60 条播放进度成功延后至首访解码" : "冷启存在冗余写入或懒解码异常（writes=\(writes), removes=\(removes)）",
            metrics: [
                ("coldInit", PerformanceAcceptanceReport.formatMs(initMs)),
                ("lazyDecode60", PerformanceAcceptanceReport.formatMs(lazyMs)), ("writes", "\(writes)"),
                ("removes", "\(removes)"), ("eagerDecode", boolText(decodedOnInit)),
            ])
    }
    static func runRuntimeSnapshotIsolationCheck() async -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        let suiteName = "cc.bili.selfTest.snapshot.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return makeCheck(
                "snapshot_isolation", "降重绘", "Root / Dynamic 快照订阅隔离", status: .fail, started: 0,
                summary: "无法创建临时 UserDefaults")
        }
        defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }
        defaults.removePersistentDomain(forName: suiteName)
        let store = LibraryStore(userDefaults: defaults)
        let rootSnapshotStore = RootRuntimeSettingsStore()
        rootSnapshotStore.bind(store)
        let dynamicSnapshotStore = DynamicRuntimeSettingsStore(libraryStore: store)
        var rootPulses = 0
        var dynamicPulses = 0
        let c1 = rootSnapshotStore.objectWillChange.sink { _ in rootPulses += 1 }
        let c2 = dynamicSnapshotStore.objectWillChange.sink { _ in dynamicPulses += 1 }
        defer {
            c1.cancel()
            c2.cancel()
        }
        store.setPreferredVideoQuality(80)
        store.setDanmakuEnabled(!store.danmakuEnabled)
        try? await Task.sleep(nanoseconds: 40_000_000)
        let spuriousRoot = rootPulses
        let spuriousDynamic = dynamicPulses
        _ = store.setAppTintColorHex("#007AFF")
        store.setDynamicFeedLayoutMode(store.dynamicFeedLayoutMode == .waterfall ? .list : .waterfall)
        try? await Task.sleep(nanoseconds: 40_000_000)
        let targetedRoot = rootPulses - spuriousRoot
        let targetedDynamic = dynamicPulses - spuriousDynamic
        let passed = spuriousRoot == 0 && spuriousDynamic == 0 && targetedRoot == 1 && targetedDynamic == 1
        return makeCheck(
            "snapshot_isolation", "降重绘", "Root / Dynamic 快照订阅隔离", status: passed ? .pass : .fail, started: started,
            summary: passed
                ? "无关配置变更零扩散（0/0），关联偏好变更精确触发（1/1）"
                : "快照隔离不符合预期（spurious=\(spuriousRoot)/\(spuriousDynamic), targeted=\(targetedRoot)/\(targetedDynamic)）",
            metrics: [
                ("spuriousRoot", "\(spuriousRoot)"), ("spuriousDynamic", "\(spuriousDynamic)"),
                ("targetedRoot", "\(targetedRoot)"), ("targetedDynamic", "\(targetedDynamic)"),
            ])
    }
    static func runDynamicCellStoreBenchmark() -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        do {
            let page1 = try (0..<30).map { idx in
                try makeSyntheticDynamicItem(
                    id: "self-dyn-\(idx)", text: idx % 3 == 0 ? "短文本动态 \(idx)" : "多图文动态性能基准样本 \(idx) 用于校验复用和瀑布流稳定性",
                    width: idx % 3 == 0 ? nil : (idx % 2 == 0 ? 800 : 1200),
                    height: idx % 3 == 0 ? nil : (idx % 2 == 0 ? 1200 : 800))
            }
            let page2 = try (30..<60).map { idx in
                try makeSyntheticDynamicItem(
                    id: "self-dyn-\(idx)", text: "第二页动态 \(idx)", width: idx % 2 == 0 ? 900 : 1280,
                    height: idx % 2 == 0 ? 1100 : 720)
            }
            var cellStore = DynamicFeedCellStore()
            let t1 = CACurrentMediaTime()
            let cellsPage1 = cellStore.update(with: page1)
            let page1BuildMs = (CACurrentMediaTime() - t1) * 1_000
            let t2 = CACurrentMediaTime()
            let cellsPage2 = cellStore.update(with: page1 + page2)
            let page2UpdateMs = (CACurrentMediaTime() - t2) * 1_000
            let planner = DynamicWaterfallLayoutPlanner()
            let tPlan1 = CACurrentMediaTime()
            let cols1 = planner.columns(for: cellsPage1, columnCount: 2, cardWidth: 185)
            let plan1Ms = (CACurrentMediaTime() - tPlan1) * 1_000
            var initialColumnByID: [String: Int] = [:]
            for (cIdx, col) in cols1.enumerated() { for cell in col { initialColumnByID[cell.id] = cIdx } }
            let tPlan2 = CACurrentMediaTime()
            let cols2 = planner.columns(for: cellsPage2, columnCount: 2, cardWidth: 185)
            let plan2Ms = (CACurrentMediaTime() - tPlan2) * 1_000
            var shiftedCount = 0
            for (cIdx, col) in cols2.enumerated() {
                for cell in col where initialColumnByID[cell.id] != nil && initialColumnByID[cell.id] != cIdx {
                    shiftedCount += 1
                }
            }
            let passed = cellStore.buildCount == 60 && cellStore.reuseCount == 30 && shiftedCount == 0
            return makeCheck(
                "dynamic_cell_store", "动态缓存", "DynamicFeedCellStore 复用与瀑布流排布（60 条）", status: passed ? .pass : .fail,
                started: started,
                summary: passed
                    ? "翻页 30/30 全部命中复用，瀑布流 60 条排布零跳列"
                    : "缓存复用或瀑布流列稳定异常（reuse=\(cellStore.reuseCount), shifted=\(shiftedCount)）",
                metrics: [
                    ("page1Build30", PerformanceAcceptanceReport.formatMs(page1BuildMs)),
                    ("page2Append30", PerformanceAcceptanceReport.formatMs(page2UpdateMs)),
                    ("reused", "\(cellStore.reuseCount)/30"),
                    ("waterfallPlan60", PerformanceAcceptanceReport.formatMs(plan1Ms + plan2Ms)),
                    ("columnShifts", "\(shiftedCount)"),
                ])
        } catch {
            return makeCheck(
                "dynamic_cell_store", "动态缓存", "DynamicFeedCellStore 复用与瀑布流排布（60 条）", status: .fail, started: started,
                summary: "样本构造失败：\(error.localizedDescription)")
        }
    }
    static func runImageCacheAndFormatterBenchmark() async -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        let displayCache = RemoteImageDisplayMemoryCache.shared
        let benchKey = "self-test-display-cache-\(UUID().uuidString)"
        let tinyImage = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { ctx in
            UIColor.systemPink.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        displayCache.store(tinyImage, for: benchKey)
        let cacheStart = CACurrentMediaTime()
        var cacheHits = 0
        for _ in 0..<500 where displayCache.image(for: benchKey) != nil { cacheHits += 1 }
        let cacheMs = (CACurrentMediaTime() - cacheStart) * 1_000
        let fmtStart = CACurrentMediaTime()
        let baseTimestamp = Int(Date().timeIntervalSince1970) - 86_400 * 400
        let sampleDate = Date(timeIntervalSince1970: TimeInterval(baseTimestamp))
        var fmtValid = true
        for offset in 0..<334 {
            let ts = baseTimestamp + offset * 60
            if BiliFormatters.relativeTime(ts).isEmpty || BiliFormatters.publishDate(ts).isEmpty
                || BiliFormatters.accountMessageDateTime(sampleDate) == nil
            {
                fmtValid = false
            }
        }
        let fmtMs = (CACurrentMediaTime() - fmtStart) * 1_000
        let concurrentOK = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<4 {
                group.addTask {
                    for _ in 0..<50 {
                        if BiliFormatters.publishDate(baseTimestamp).isEmpty
                            || BiliFormatters.accountMessageDateTime(sampleDate) == nil
                        {
                            return false
                        }
                    }
                    return true
                }
            }
            var allOK = true
            for await ok in group { allOK = allOK && ok }
            return allOK
        }
        let displayStats = displayCache.statistics()
        let remoteStats = await RemoteImageCache.shared.statistics()
        let passed = cacheHits == 500 && fmtValid && concurrentOK
        return makeCheck(
            "image_cache_and_formatters", "缓存与格式化", "图片显示缓存热路径与 BiliFormatters 并发基准", status: passed ? .pass : .fail,
            started: started,
            summary: passed
                ? "500 次显示缓存查表 \(PerformanceAcceptanceReport.formatMs(cacheMs))，1000 次日期格式化 \(PerformanceAcceptanceReport.formatMs(fmtMs)) 且并发安全"
                : "缓存命中或格式化并发校验未通过",
            metrics: [
                ("displayCache500", PerformanceAcceptanceReport.formatMs(cacheMs)),
                ("perLookup", String(format: "%.2fµs", (cacheMs * 1_000) / 500.0)),
                ("formatters1000", PerformanceAcceptanceReport.formatMs(fmtMs)),
                ("sessionDisplayHit/Miss", "\(displayStats.hits)/\(displayStats.misses)"),
                ("remoteMemEntries", "\(remoteStats.memoryEntryCount)"),
                ("remoteDisk", ResourceCacheByteFormatter.bytes(remoteStats.diskUsage)),
            ])
    }
    static func runHitchMonitorGateCheck(libraryStore: LibraryStore) -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        let overlayEnabled = libraryStore.playerPerformanceOverlayEnabled
        let expectedShouldMonitor = PlaybackHitchMonitor.shouldMonitor(
            isPerformanceOverlayEnabled: overlayEnabled, isSelfTestRequested: PlaybackHitchSelfTest.isRequested)
        let isActiveNow = PlaybackHitchMonitor.shared.isMonitoringActive
        let (status, summary): (PerformanceAcceptanceCheckStatus, String) =
            if !expectedShouldMonitor && !isActiveNow {
                (.pass, "性能浮层关闭时探针门控为 false 且未挂载主线程 CADisplayLink")
            } else if expectedShouldMonitor { (.warn, "当前手动开启了“播放性能诊断浮层”，探针门控按预期为 true（日常使用建议关闭）") } else {
                (.fail, "性能浮层已关闭，但 PlaybackHitchMonitor 仍处于活跃状态")
            }
        return makeCheck(
            "hitch_monitor_gate", "播放功耗", "PlaybackHitchMonitor 门控检查", status: status, started: started,
            summary: summary,
            metrics: [
                ("overlayEnabled", boolText(overlayEnabled)), ("shouldMonitor", boolText(expectedShouldMonitor)),
                ("isActiveNow", boolText(isActiveNow)),
            ])
    }
    static func runLiveFeedsCheck(api: BiliAPIClient, isLoggedIn: Bool) async -> (
        PerformanceAcceptanceCheckResult, Int?, String?
    ) {
        let started = CACurrentMediaTime()
        var metrics: [(String, String)] = []
        var sampleAID: Int?
        var sampleCoverURL: String?
        var homeCount = 0
        var homeError: String?
        let homeStart = CACurrentMediaTime()
        do {
            let videos = try await api.fetchRecommendFeed(freshIndex: 0, limit: 12)
            let homeMs = (CACurrentMediaTime() - homeStart) * 1_000
            homeCount = videos.count
            sampleAID = videos.compactMap(\.aid).first { $0 > 0 }
            let normalizedPics = videos.compactMap { $0.pic?.normalizedBiliURL() }.filter { !$0.isEmpty }
            sampleCoverURL = normalizedPics.first { $0.contains("hdslb.com") } ?? normalizedPics.first
            metrics += [("homeRTT", PerformanceAcceptanceReport.formatMs(homeMs)), ("homeItems", "\(videos.count)")]
        } catch {
            homeError = error.localizedDescription
            metrics.append(("homeError", error.localizedDescription))
        }
        var dynamicError: String?
        if isLoggedIn {
            let dynStart = CACurrentMediaTime()
            do {
                let page = try await api.fetchDynamicFeed(offset: nil, kind: .all, hostMID: nil, bypassCache: false)
                let dynMs = (CACurrentMediaTime() - dynStart) * 1_000
                var cellStore = DynamicFeedCellStore()
                let buildStart = CACurrentMediaTime()
                let cells = cellStore.update(with: page.items ?? [])
                let buildMs = (CACurrentMediaTime() - buildStart) * 1_000
                metrics += [
                    ("dynamicRTT", PerformanceAcceptanceReport.formatMs(dynMs)), ("dynamicItems", "\(cells.count)"),
                    ("dynamicModelBuild", PerformanceAcceptanceReport.formatMs(buildMs)),
                ]
            } catch {
                dynamicError = error.localizedDescription
                metrics.append(("dynamicError", error.localizedDescription))
            }
        } else {
            metrics.append(("dynamic", "游客态跳过"))
        }
        let (status, summary): (PerformanceAcceptanceCheckStatus, String) =
            if let homeError { (.fail, "首页推荐实测失败：\(homeError)") } else if let dynamicError {
                (.warn, "首页推荐成功（\(homeCount) 条），动态首屏异常：\(dynamicError)")
            } else {
                (.pass, isLoggedIn ? "首页推荐（\(homeCount) 条）与动态首屏真实接口均加载正常" : "首页推荐真实接口加载正常（\(homeCount) 条；未登录跳过动态）")
            }
        let result = makeCheck(
            "live_home_and_dynamic", "真实接口", "首页推荐与动态首屏实测", status: status, started: started, summary: summary,
            metrics: metrics)
        return (result, sampleAID, sampleCoverURL)
    }
    static func runLiveCommentsCheck(api: BiliAPIClient, sampleAID: Int?) async -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        let targetAID = sampleAID ?? 170001
        var channelLabel = (await api.canUseCommentsGrpcChannel()) ? "gRPC" : "Web"
        var metrics: [(String, String)] = [("channel", channelLabel), ("sampleAID", "\(targetAID)")]
        do {
            let p1Start = CACurrentMediaTime()
            let page1 = try await api.fetchComments(aid: targetAID, cursor: "", sort: .hot)
            let p1Ms = (CACurrentMediaTime() - p1Start) * 1_000
            channelLabel = page1.source == .grpc ? "gRPC" : "Web"
            metrics[0] = ("channel", channelLabel)
            let page1Count = page1.replies?.count ?? 0
            metrics += [("page1RTT", PerformanceAcceptanceReport.formatMs(p1Ms)), ("page1Count", "\(page1Count)")]
            if page1.cursor?.isEnd != true, let nextCursor = page1.cursor?.effectiveNext {
                let p2Start = CACurrentMediaTime()
                let page2 = try await api.fetchComments(
                    aid: targetAID, cursor: nextCursor, sort: .hot, cursorSource: page1.source)
                let p2Ms = (CACurrentMediaTime() - p2Start) * 1_000
                let page2Count = page2.replies?.count ?? 0
                metrics += [("page2RTT", PerformanceAcceptanceReport.formatMs(p2Ms)), ("page2Count", "\(page2Count)")]
                return makeCheck(
                    "live_comments_pagination", "真实接口", "评论首屏与第 2 页分页实测", status: .pass, started: started,
                    summary: "走 \(channelLabel) 通道完成首屏（\(page1Count) 条）+ 第 2 页续页（\(page2Count) 条）", metrics: metrics)
            }
            metrics.append(("page2", "仅1页"))
            return makeCheck(
                "live_comments_pagination", "真实接口", "评论首屏与第 2 页分页实测", status: .pass, started: started,
                summary: "走 \(channelLabel) 通道完成评论首屏（\(page1Count) 条，样本无更多分页）", metrics: metrics)
        } catch {
            metrics.append(("error", error.localizedDescription))
            return makeCheck(
                "live_comments_pagination", "真实接口", "评论首屏与第 2 页分页实测", status: .fail, started: started,
                summary: "\(channelLabel) 评论拉取失败：\(error.localizedDescription)", metrics: metrics)
        }
    }
    static func runScrollFPSCheck(scrollBenchmark: PerformanceAcceptanceScrollBenchmarkController) async
        -> PerformanceAcceptanceCheckResult
    {
        let started = CACurrentMediaTime()
        guard let sample = await scrollBenchmark.run(durationSeconds: 2.0) else {
            return makeCheck(
                "scroll_frame_rate", "真机帧率", "2 秒高速滚动帧率采样", status: .skipped, started: started, summary: "滚动采样容器未挂载，已跳过"
            )
        }
        let isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let status: PerformanceAcceptanceCheckStatus =
            if sample.hitchCount == 0
                && (sample.maxScreenFPS < 120 || isLowPower || sample.p95FrameMilliseconds <= 12.5)
            { .pass } else if (sample.hitchCount == 0 && sample.p95FrameMilliseconds <= 20.0) || sample.hitchCount <= 3
            { .warn } else { .fail }
        return makeCheck(
            "scroll_frame_rate", "真机帧率", "2 秒高刷滚动帧率采样", status: status, started: started,
            summary: String(
                format: "平均 %.1f FPS · p95 %.1fms · 掉帧 %d 次（屏幕上限 %dHz）", sample.averageFPS, sample.p95FrameMilliseconds,
                sample.hitchCount, sample.maxScreenFPS),
            metrics: [
                ("avgFPS", String(format: "%.1f", sample.averageFPS)),
                ("avgFrame", String(format: "%.1fms", sample.averageFrameMilliseconds)),
                ("p95Frame", String(format: "%.1fms", sample.p95FrameMilliseconds)),
                ("maxFrame", String(format: "%.1fms", sample.maxFrameMilliseconds)),
                ("hitches", "\(sample.hitchCount)"), ("frames", "\(sample.frameCount)"),
                ("screenMaxHz", "\(sample.maxScreenFPS)"), ("requestedHz", "\(sample.maxScreenFPS)"),
            ])
    }
    static func runCDNThumbnailSavingsCheck(sampleCoverURLString: String?) async -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        let syntheticCover = "https://i0.hdslb.com/bfs/archive/selftest-cover.jpg"
        let probeSource = sampleCoverURLString?.normalizedBiliURL()
        let alignmentTarget = probeSource?.isEmpty == false ? probeSource! : syntheticCover
        let expectedPrefetchURL = alignmentTarget.biliCoverThumbnailURL(width: 480, height: 270)
        let resolved = DynamicWaterfallCoverThumbnailSizing.resolveCoverRequest(
            rawURLString: alignmentTarget, isDrawPhoto: false, cardWidth: 180, mediaHeight: 101, aspectRatio: 16.0 / 9.0
        )
        let bucketAligned =
            resolved?.targetPixelSize == 480 && resolved?.url.absoluteString == expectedPrefetchURL
            && (!alignmentTarget.contains("hdslb.com")
                || resolved?.url.absoluteString.hasSuffix(".avif") == true
                || resolved?.url.absoluteString.hasSuffix(".webp") == true)
            && (!alignmentTarget.contains("hdslb.com") || resolved?.fallbackURL?.absoluteString == alignmentTarget)
        var metrics: [(String, String)] = [
            ("waterfallBucket", "\(resolved?.targetPixelSize ?? 0)"), ("prefetchAligned", boolText(bucketAligned)),
        ]
        guard bucketAligned else {
            return makeCheck(
                "cdn_thumbnail_savings", "图片提速", "CDN .webp 缩略图降流量与预取对齐", status: .fail, started: started,
                summary: "瀑布流缩略图分档或 .webp 预取缓存键未对齐", metrics: metrics)
        }
        guard let liveCover = probeSource, liveCover.contains("hdslb.com"), let thumbURL = resolved?.url,
            let rawURL = resolved?.fallbackURL ?? URL(string: liveCover), thumbURL != rawURL
        else {
            metrics.append(("liveSample", "offline"))
            return makeCheck(
                "cdn_thumbnail_savings", "图片提速", "CDN .webp 缩略图降流量与预取对齐", status: .pass, started: started,
                summary: "瀑布流 480×270 .webp 分档与预取缓存键已对齐（无在线样本跳过流量对比）", metrics: metrics)
        }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 8
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        func fetchBytes(from url: URL) async throws -> (bytes: Int, elapsedMs: Double) {
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("https://www.bilibili.com", forHTTPHeaderField: "Referer")
            let t0 = CACurrentMediaTime()
            let (data, response) = try await session.data(for: request)
            let ms = (CACurrentMediaTime() - t0) * 1_000
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            return (data.count, ms)
        }
        do {
            let thumbResult = try await fetchBytes(from: thumbURL)
            let rawResult = try await fetchBytes(from: rawURL)
            let savedPercent =
                rawResult.bytes > 0 ? (1.0 - Double(thumbResult.bytes) / Double(rawResult.bytes)) * 100.0 : 0
            let thumbKB = Double(thumbResult.bytes) / 1024.0
            let rawKB = Double(rawResult.bytes) / 1024.0
            metrics += [
                ("thumbSize", String(format: "%.1fKB", thumbKB)), ("rawSize", String(format: "%.1fKB", rawKB)),
                ("saved", String(format: "%.1f%%", savedPercent)),
                ("thumbRTT", PerformanceAcceptanceReport.formatMs(thumbResult.elapsedMs)),
                ("rawRTT", PerformanceAcceptanceReport.formatMs(rawResult.elapsedMs)),
            ]
            let savedTraffic = thumbResult.bytes > 0 && thumbResult.bytes < rawResult.bytes
            return makeCheck(
                "cdn_thumbnail_savings", "图片提速", "CDN .webp 缩略图降流量与预取对齐", status: savedTraffic ? .pass : .warn,
                started: started,
                summary: savedTraffic
                    ? String(
                        format: "480×270 .webp 实测 %.1fKB vs 原图 %.1fKB（省流 %.1f%%），瀑布流预取键已对齐", thumbKB, rawKB,
                        savedPercent) : String(format: "缩略图与预取键已对齐，但本样本压缩幅度偏小（%.1fKB vs %.1fKB）", thumbKB, rawKB),
                metrics: metrics)
        } catch {
            metrics.append(("liveError", error.localizedDescription))
            return makeCheck(
                "cdn_thumbnail_savings", "图片提速", "CDN .webp 缩略图降流量与预取对齐", status: .warn, started: started,
                summary: "缩略图分档与预取键已对齐，实网对比采样异常：\(error.localizedDescription)", metrics: metrics)
        }
    }
    static func runLoadingAccelerationCheck(
        api: BiliAPIClient, libraryStore: LibraryStore, exercisesLiveHandoff: Bool = true
    ) async -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        let feedSource = libraryStore.homeRecommendFeedSourcePreference
        let guestMode = libraryStore.guestModeEnabled
        let defersNav = !AppDependencies.needsImmediateWBIWarmup(for: feedSource)
        let earlyPrefetchEligible = AppDependencies.shouldRunEarlyHomeRecommendPrefetch(
            feedSource: feedSource, guestModeEnabled: guestMode, arguments: ["bili"], environment: [:])
        let isConservativeEnv = PlaybackEnvironment.current.shouldPreferConservativePlayback
        let activeCommentDelayMs =
            VideoDetailViewModel.postFirstFrameCommentDelayNanoseconds(
                shouldPreferConservativePlayback: isConservativeEnv) / 1_000_000
        let activeRelatedDelayMs =
            VideoDetailViewModel.postFirstFrameRelatedDelayNanoseconds(
                shouldPreferConservativePlayback: isConservativeEnv) / 1_000_000
        let normalDelayMs =
            VideoDetailViewModel.postFirstFrameCommentDelayNanoseconds(shouldPreferConservativePlayback: false)
            / 1_000_000
        let throttledDelayMs =
            VideoDetailViewModel.postFirstFrameCommentDelayNanoseconds(shouldPreferConservativePlayback: true)
            / 1_000_000
        let normalRelatedDelayMs =
            VideoDetailViewModel.postFirstFrameRelatedDelayNanoseconds(shouldPreferConservativePlayback: false)
            / 1_000_000
        let throttledRelatedDelayMs =
            VideoDetailViewModel.postFirstFrameRelatedDelayNanoseconds(shouldPreferConservativePlayback: true)
            / 1_000_000
        let policyValid =
            normalDelayMs == 260 && throttledDelayMs == 700 && normalRelatedDelayMs == 180 && throttledRelatedDelayMs == 450
        var metrics: [(String, String)] = [
            ("feedSource", feedSource.rawValue), ("deferNav", boolText(defersNav)),
            ("earlyPrefetch", boolText(earlyPrefetchEligible)), ("conservativeEnv", boolText(isConservativeEnv)),
            ("commentPostFFDelay", "\(activeCommentDelayMs)ms"), ("relatedPostFFDelay", "\(activeRelatedDelayMs)ms"),
            ("commentPolicy", "\(normalDelayMs)ms/\(throttledDelayMs)ms"),
            ("relatedPolicy", "\(normalRelatedDelayMs)ms/\(throttledRelatedDelayMs)ms"),
        ]
        guard policyValid else {
            return makeCheck(
                "loading_acceleration_policies", "加载调度", "冷启推荐预热交接与首帧后错峰策略", status: .fail, started: started,
                summary:
                    "首帧后评论/相关推荐延迟策略异常（comment=\(normalDelayMs)/\(throttledDelayMs)ms, related=\(normalRelatedDelayMs)/\(throttledRelatedDelayMs)ms）",
                metrics: metrics)
        }
        guard exercisesLiveHandoff, earlyPrefetchEligible else {
            metrics.append(("handoff", exercisesLiveHandoff ? "guestWebSkipped" : "staticOnly"))
            return makeCheck(
                "loading_acceleration_policies", "加载调度", "冷启推荐预热交接与首帧后错峰策略", status: .pass, started: started,
                summary:
                    "调度策略正常（源=\(feedSource.rawValue)、延后/nav=\(defersNav ? "开" : "关")、当前首帧评论/相关延迟=\(activeCommentDelayMs)ms/\(activeRelatedDelayMs)ms）",
                metrics: metrics)
        }
        let prewarmStart = CACurrentMediaTime()
        await api.prewarmInitialRecommendFeed()
        metrics.append(
            ("prewarmRTT", PerformanceAcceptanceReport.formatMs((CACurrentMediaTime() - prewarmStart) * 1_000)))
        do {
            let handoffStart = CACurrentMediaTime()
            let videos = try await api.fetchRecommendFeed(freshIndex: 0)
            let handoffMs = (CACurrentMediaTime() - handoffStart) * 1_000
            metrics += [
                ("handoffRTT", PerformanceAcceptanceReport.formatMs(handoffMs)), ("handoffItems", "\(videos.count)"),
            ]
            let instantHandoff = !videos.isEmpty && handoffMs < 50.0
            return makeCheck(
                "loading_acceleration_policies", "加载调度", "冷启推荐预热交接与首帧后错峰策略", status: instantHandoff ? .pass : .warn,
                started: started,
                summary: instantHandoff
                    ? "预热交接命中仅 \(PerformanceAcceptanceReport.formatMs(handoffMs))（\(videos.count) 条），延后/nav=\(defersNav ? "开" : "关")，当前首帧评论/相关延迟=\(activeCommentDelayMs)ms/\(activeRelatedDelayMs)ms"
                    : "预热交接未瞬时命中（handoff=\(PerformanceAcceptanceReport.formatMs(handoffMs))，\(videos.count) 条），当前首帧评论/相关延迟=\(activeCommentDelayMs)ms/\(activeRelatedDelayMs)ms",
                metrics: metrics)
        } catch {
            metrics.append(("handoffError", error.localizedDescription))
            return makeCheck(
                "loading_acceleration_policies", "加载调度", "冷启推荐预热交接与首帧后错峰策略", status: .warn, started: started,
                summary: "首帧评论延迟策略正常（\(activeCommentDelayMs)ms），但推荐交接实测失败：\(error.localizedDescription)",
                metrics: metrics)
        }
    }
    static func runHomeColdStartSnapshotCheck(libraryStore: LibraryStore, sessionStore: SessionStore) async
        -> PerformanceAcceptanceCheckResult
    {
        let started = CACurrentMediaTime()
        let guestMode = libraryStore.guestModeEnabled
        let feedSource = libraryStore.homeRecommendFeedSourcePreference
        let identityKey = sessionStore.recommendCacheIdentityKey(guestModeEnabled: guestMode)
        let diskReadStart = CACurrentMediaTime()
        let diskSnapshot = await Task.detached(priority: .userInitiated) {
            HomeFeedSnapshotCache.load(
                mode: .recommend, guestModeEnabled: guestMode, recommendSource: feedSource,
                accountIdentityKey: identityKey)
        }.value
        let diskReadMs = (CACurrentMediaTime() - diskReadStart) * 1_000
        let suiteName = "cc.bili.selftest.homeSnapshot.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let isolatedLibrary = LibraryStore(userDefaults: defaults)
        let isolatedAPI = BiliAPIClient(
            session: URLSession(configuration: .ephemeral), sessionStore: sessionStore, libraryStore: isolatedLibrary,
            homeRecommendDiagnosticsStore: .shared)
        let isolatedStorage = HomeFeedSnapshotStorage(
            delay: 0.01, read: { _ in nil }, write: { _, _, _ in }, removeAll: {})
        let model = HomeViewModel(
            api: isolatedAPI, libraryStore: isolatedLibrary, sessionStore: sessionStore,
            snapshotStorage: isolatedStorage)
        var bannerGuardPassed = false
        if let cachedVideo = try? makeSyntheticVideoItem(aid: 1001, bvid: "BV1ColdCached"),
            let freshVideo = try? makeSyntheticVideoItem(aid: 1002, bvid: "BV1ColdFresh")
        {
            model.updateFeed([cachedVideo])
            model.isDisplayingColdStartSnapshot = true
            model.setBackgroundColdStartRefreshing(true)
            model.markColdStartScrollInteractionIfNeeded()
            model.stagePendingColdStartFreshVideos([freshVideo])
            let stayedOnCached =
                model.videos.map(\.bvid) == ["BV1ColdCached"] && model.hasUserScrolledDuringColdStartRefresh
                && model.pendingColdStartFreshCount == 1
            model.applyPendingColdStartFreshVideos()
            let appliedFreshWithDivider =
                model.videos.map(\.bvid) == ["BV1ColdFresh", "BV1ColdCached"] && model.lastSeenMarkerIndex == 1
                && model.pendingColdStartFreshCount == 0
            bannerGuardPassed = stayedOnCached && appliedFreshWithDivider
        }
        let diskHit = diskSnapshot?.videos.isEmpty == false
        let diskCount = diskSnapshot?.videos.count ?? 0
        let summary: String =
            if !bannerGuardPassed { "首页冷启防跳动胶囊逻辑校验失败" } else if diskHit {
                "本地首页快照读取仅 \(PerformanceAcceptanceReport.formatMs(diskReadMs))（\(diskCount) 条），二次冷启可秒开且滑动防跳动策略正常"
            } else { "冷启防跳动胶囊逻辑正常；当前账号暂无磁盘快照（返回首页加载一次后二次冷启即秒开）" }
        return makeCheck(
            "home_cold_start_snapshot", "首页冷启", "首页冷启快照秒开与防跳动胶囊", status: bannerGuardPassed ? .pass : .fail,
            started: started, summary: summary,
            metrics: [
                ("diskSnapshotHit", boolText(diskHit)), ("diskSnapshotCount", "\(diskCount)"),
                ("diskReadMs", PerformanceAcceptanceReport.formatMs(diskReadMs)),
                ("scrollBannerGuard", bannerGuardPassed ? "pass" : "fail"), ("feedSource", feedSource.rawValue),
            ])
    }
    static func runCDNRoutingAndThroughputCheck(
        api: BiliAPIClient, libraryStore: LibraryStore, exercisesLiveProbe: Bool = true
    ) async -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        let cosov = URL(string: "https://upos-sz-mirrorcosov.bilivideo.com/upgcxcode/01/v.m4s?os=cosovbv&upsig=cosov")!
        let akamai = URL(
            string: "https://upos-hz-mirrorakam.akamaized.net/upgcxcode/01/v.m4s?os=akam&hdnts=exp%3D1~hmac%3Dabc")!
        let mcdn = URL(string: "https://xy11x22x33x44xy.mcdn.bilivideo.cn:4483/v1/resource/v.m4s?t=1")!
        let hw = URL(string: "https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/01/v.m4s?os=hw&upsig=hw")!
        let akamaiOK =
            PlaybackCDNPreference.akamai.preferredURLs(primary: cosov, backups: [akamai]).primary?.absoluteString
            == akamai.absoluteString
            && PlaybackCDNPreference.akamai.preferredURLs(primary: cosov, backups: []).primary?.absoluteString
                == cosov.absoluteString
        let pcdnAvoided =
            PlaybackCDNPreference.automatic.preferredURLs(primary: mcdn, backups: [hw]).primary == hw
            && PlaybackCDNPreference.backupURL.preferredURLs(primary: mcdn, backups: [cosov]).primary == cosov
            && PlaybackCDNPreference.backupURL.preferredURLs(primary: mcdn, backups: []).primary?.host
                == "proxy-tf-all-ws.bilivideo.com"
        let throttled = PlaybackCDNProbeResult(
            preference: .cos, elapsedMilliseconds: 25, didSucceed: true, errorDescription: nil,
            probeMode: .realPlaybackURL, measuredBytes: 262_144, downloadKilobytesPerSecond: 300)
        let fast = PlaybackCDNProbeResult(
            preference: .hw, elapsedMilliseconds: 55, didSucceed: true, errorDescription: nil,
            probeMode: .realPlaybackURL, measuredBytes: 262_144, downloadKilobytesPerSecond: 10_240)
        let throughputOrderValid = PlaybackCDNProbeService.sortedResults([throttled, fast]).first?.preference == .hw
        let activePref = libraryStore.playbackCDNPreference
        let effectivePref = libraryStore.effectivePlaybackCDNPreference
        let existingSnapshot = libraryStore.playbackCDNProbeSnapshotForCurrentContext
        var metrics: [(String, String)] = [
            ("akamaiIntact", boolText(akamaiOK)), ("pcdnAvoided", boolText(pcdnAvoided)),
            ("throughputSort", boolText(throughputOrderValid)), ("cdnPref", activePref.rawValue),
            ("effectiveCDN", effectivePref.rawValue),
            ("audioIndependent", boolText(libraryStore.prefersBackupAudioURL)),
        ]
        if let existingRecommended = existingSnapshot?.recommendedPreference.flatMap({
            existingSnapshot?.result(for: $0)
        }) {
            metrics.append(
                (
                    "cachedProbe",
                    "\(existingRecommended.preference.rawValue)(\(existingRecommended.formattedMetricsSummary))"
                ))
        }
        guard akamaiOK && pcdnAvoided && throughputOrderValid else {
            return makeCheck(
                "cdn_routing_and_throughput", "CDN 链路", "CDN 防 PCDN / Akamai 签名与吞吐测速", status: .fail, started: started,
                summary: "CDN 路由或吞吐排序校验异常", metrics: metrics)
        }
        guard exercisesLiveProbe else {
            metrics.append(("liveProbe", "staticOnly"))
            return makeCheck(
                "cdn_routing_and_throughput", "CDN 链路", "CDN 防 PCDN / Akamai 签名与吞吐测速", status: .pass, started: started,
                summary: "Akamai 签名保留、自动/备用避开 PCDN 与限速节点降权全部通过", metrics: metrics)
        }
        do {
            let resolved = libraryStore.resolvedPlaybackCDNProbeVideo
            let playData = try await api.fetchPlayURLUncached(bvid: resolved.video.bvid, cid: resolved.video.cid)
            let urls = PlaybackCDNSettingsProbe.playbackURLs(in: playData)
            guard !urls.isEmpty else {
                metrics.append(("liveProbe", "noURLs"))
                return makeCheck(
                    "cdn_routing_and_throughput", "CDN 链路", "CDN 防 PCDN / Akamai 签名与吞吐测速", status: .warn,
                    started: started, summary: "路由策略全部通过，但样本未返回可用播放流", metrics: metrics)
            }
            let targetPref = effectivePref.isManualHost ? effectivePref : .hw
            let targetURL =
                targetPref.preferredURLs(primary: urls.first, backups: Array(urls.dropFirst())).primary ?? urls[0]
            var request = URLRequest(url: targetURL)
            request.httpMethod = "GET"
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            request.timeoutInterval = 4.0
            request.setValue("bytes=0-262143", forHTTPHeaderField: "Range")
            request.setValue("https://www.bilibili.com", forHTTPHeaderField: "Referer")
            request.setValue(BiliURLSessionFactory.mobileUserAgent, forHTTPHeaderField: "User-Agent")
            let t0 = CACurrentMediaTime()
            let (data, response) = try await BiliNetworkRetry.data(
                sessionProvider: { BiliPlaybackNetworkSessionPool.shared.playbackProbeSessionLease() },
                request: request, policy: .playbackProbe)
            let sec = max(CACurrentMediaTime() - t0, 0.005)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let kbps = (Double(data.count) / 1024.0) / sec
            let speedText = kbps >= 1024 ? String(format: "%.1f MB/s", kbps / 1024.0) : "\(Int(kbps.rounded())) KB/s"
            let elapsedMs = Int(sec * 1_000)
            metrics += [
                ("liveNode", targetPref.rawValue), ("liveHTTP", "\(statusCode)"), ("liveBytes", "\(data.count)"),
                ("liveRTT", "\(elapsedMs)ms"), ("liveSpeed", speedText),
            ]
            let ok = (statusCode == 206 || statusCode == 200) && data.count >= 8 * 1024
            return makeCheck(
                "cdn_routing_and_throughput", "CDN 链路", "CDN 防 PCDN / Akamai 签名与吞吐测速", status: ok ? .pass : .warn,
                started: started,
                summary: ok
                    ? "防 PCDN 与 Akamai 签名校验通过；实测 \(targetPref.title) 256KB 耗时 \(elapsedMs)ms（\(speedText)）"
                    : "路由策略通过，但实测节点返回 HTTP \(statusCode)（\(data.count)B）", metrics: metrics)
        } catch {
            metrics.append(("liveError", error.localizedDescription))
            return makeCheck(
                "cdn_routing_and_throughput", "CDN 链路", "CDN 防 PCDN / Akamai 签名与吞吐测速", status: .warn, started: started,
                summary: "防 PCDN 与 Akamai 签名校验通过，实网单节点吞吐抽测异常：\(error.localizedDescription)", metrics: metrics)
        }
    }
    static func runVideoCodecDefaultAndAV1GateCheck(libraryStore: LibraryStore) -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        let av1SupportedOrder = VideoCodecPreference.defaultPreference(supportsAV1Decode: true).codecOrder
        let av1UnsupportedOrder = VideoCodecPreference.defaultPreference(supportsAV1Decode: false).codecOrder
        let suiteName = "cc.bili.selftest.codec.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("av1", forKey: VideoCodecPreference.storageKey)
        let strippedStoredOrder = VideoCodecPreference.stored(in: defaults, supportsAV1Decode: false).codecOrder
        let deviceSupportsAV1 = PlaybackCodecPolicy.canDecodeAV1
        let activeOrder = libraryStore.videoCodecPreference.codecOrder
        let policyValid =
            av1SupportedOrder == [.av1, .hevc, .h264] && av1UnsupportedOrder == [.hevc, .h264]
            && strippedStoredOrder == [.hevc, .h264] && (deviceSupportsAV1 || !activeOrder.contains(.av1))
        let activeOrderText = activeOrder.map(\.title).joined(separator: "→")
        let defaultOrderText = VideoCodecPreference.defaultValue.codecOrder.map(\.title).joined(separator: "→")
        return makeCheck(
            "codec_default_and_av1_gate", "解码策略", "默认解码顺序与 AV1 硬解门控", status: policyValid ? .pass : .fail,
            started: started,
            summary: policyValid
                ? "设备 AV1 硬解=\(deviceSupportsAV1 ? "支持" : "不支持")，默认顺序=\(defaultOrderText)，当前生效=\(activeOrderText)"
                : "默认解码顺序或不支持 AV1 设备关闭门控校验异常",
            metrics: [
                ("deviceAV1", boolText(deviceSupportsAV1)), ("defaultOrder", defaultOrderText),
                ("activeOrder", activeOrderText),
                ("unsupportedFallback", av1UnsupportedOrder.map(\.title).joined(separator: "→")),
            ])
    }
    private static func makeSyntheticVideoItem(aid: Int, bvid: String) throws -> VideoItem {
        let json = """
            {"aid":\(aid),"bvid":"\(bvid)","cid":\(aid * 10),"title":"SelfTestVideo","pic":"https://i0.hdslb.com/bfs/archive/\(bvid).jpg","duration":120,"owner":{"mid":1001,"name":"SelfTestUP"},"stat":{"view":1000,"danmaku":10,"like":50}}
            """
        return try JSONDecoder.bili.decode(VideoItem.self, from: Data(json.utf8))
    }
    private static func formatStartupBaselineLines() -> [String] {
        StageOneBaselineMetricsStore.shared.history.snapshots.suffix(8).reversed().map { snap in
            let time = PlayerDiagnosticsTimestampFormatter.iso8601UTCString(for: snap.launchStartedAt)
            let interactive = snap.homeFirstInteractiveMilliseconds.map { "\($0)ms" } ?? "-"
            let homeData = snap.homeFirstDataMilliseconds.map { "\($0)ms" } ?? "-"
            let dynData = snap.dynamicFirstDataMilliseconds.map { "\($0)ms" } ?? "-"
            let warmupStart = snap.startupWarmupStartedMilliseconds.map { "\($0)ms" } ?? "-"
            let warmupEnd = snap.startupWarmupFinishedMilliseconds.map { "\($0)ms" } ?? "-"
            return
                "\(time) | 首交互=\(interactive) · 首页首数=\(homeData) · 动态首数=\(dynData) · 预热=\(warmupStart)->\(warmupEnd) · 网络合流=\(snap.networkRefreshBatchCount)/\(snap.networkRawChangeCount)"
        }
    }
    private static func makeSyntheticDynamicItem(id: String, text: String, width: Int?, height: Int?) throws
        -> DynamicFeedItem
    {
        let drawJSON =
            if let width, let height {
                #""major":{"type":"MAJOR_TYPE_DRAW","draw":{"id":1,"items":[{"src":"https://i0.hdslb.com/bfs/new_dyn/\#(id).jpg","width":\#(width),"height":\#(height)}]}}"#
            } else { #""major":null"# }
        let json = """
            {"id_str":"\(id)","type":"DYNAMIC_TYPE_DRAW","modules":{"module_author":{"mid":1001,"name":"BenchmarkUP","face":"https://i0.hdslb.com/bfs/face/bench.jpg","pub_time":"1分钟前"},"module_dynamic":{"desc":{"text":"\(text)","rich_text_nodes":[{"type":"RICH_TEXT_NODE_TYPE_TEXT","text":"\(text)"}]},\(drawJSON)}}}
            """
        return try JSONDecoder.bili.decode(DynamicFeedItem.self, from: Data(json.utf8))
    }
    private static func hardwareModelIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let bytes = withUnsafeBytes(of: &systemInfo.machine) { $0.prefix { $0 != 0 } }
        return String(decoding: bytes, as: UTF8.self)
    }
    private static func networkLabel(_ networkClass: PlaybackEnvironment.NetworkClass) -> String {
        switch networkClass {
        case .wifi: "Wi-Fi"
        case .cellular: "蜂窝"
        case .constrained: "受限网络"
        case .unknown: "未知"
        }
    }
    private static func thermalLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }
}

private nonisolated final class AcceptanceWriteTrackingUserDefaults: UserDefaults, @unchecked Sendable {
    private struct Counts: Sendable {
        var writeCount = 0
        var removeCount = 0
    }
    private let counts = OSAllocatedUnfairLock(initialState: Counts())
    var writeCount: Int { counts.withLock { $0.writeCount } }
    var removeCount: Int { counts.withLock { $0.removeCount } }
    func resetCounters() {
        counts.withLock {
            $0.writeCount = 0
            $0.removeCount = 0
        }
    }
    private func recordWrite() { counts.withLock { $0.writeCount += 1 } }
    override func set(_ value: Any?, forKey defaultName: String) {
        recordWrite()
        super.set(value, forKey: defaultName)
    }
    override func set(_ value: Bool, forKey defaultName: String) {
        recordWrite()
        super.set(value, forKey: defaultName)
    }
    override func set(_ value: Int, forKey defaultName: String) {
        recordWrite()
        super.set(value, forKey: defaultName)
    }
    override func set(_ value: Double, forKey defaultName: String) {
        recordWrite()
        super.set(value, forKey: defaultName)
    }
    override func removeObject(forKey defaultName: String) {
        counts.withLock { $0.removeCount += 1 }
        super.removeObject(forKey: defaultName)
    }
}

struct PerformanceAcceptanceSelfTestView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @ObservedObject var libraryStore: LibraryStore
    @StateObject private var runner = PerformanceAcceptanceSelfTestRunner()
    @StateObject private var scrollBenchmark = PerformanceAcceptanceScrollBenchmarkController()
    @State private var didCopyReport = false
    @State private var resetCopyTask: Task<Void, Never>?
    var body: some View {
        Form {
            controlSection
            Section("实机滚动帧率采样区") {
                PerformanceAcceptanceScrollTrackRepresentable(controller: scrollBenchmark).frame(height: 116).clipShape(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                ).listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            }
            if !runner.checks.isEmpty { resultsSection }
            if let report = runner.report {
                let markdown = report.formattedMarkdownReport()
                Section("汇总与导出") {
                    LabeledContent("通过 / 警告 / 失败 / 跳过") {
                        Text("\(report.passCount) / \(report.warnCount) / \(report.failCount) / \(report.skippedCount)")
                            .monospacedDigit()
                    }
                    LabeledContent("总耗时") {
                        Text(PerformanceAcceptanceReport.formatMs(report.totalElapsedMilliseconds)).monospacedDigit()
                    }
                    Button {
                        copyReport(report)
                    } label: {
                        Label(
                            didCopyReport ? "已复制到剪贴板" : "一键复制完整测试报告",
                            systemImage: didCopyReport ? "checkmark" : "doc.on.doc")
                    }.accessibilityIdentifier("mine.diagnostics.performanceSelfTest.copyBottom")
                    ShareLink(item: markdown) { Label("分享测试报告文本", systemImage: "square.and.arrow.up") }
                }
                Section("报告预览（可直接粘贴发送）") {
                    Text(markdown).font(.caption2.monospaced()).textSelection(.enabled).fixedSize(
                        horizontal: false, vertical: true)
                }
            }
        }.tint(libraryStore.appTintColor).formStyle(.grouped).standardPageHorizontalContentMargins()
            .nativeTopScrollEdgeEffect().navigationTitle("一键性能验收自测").toolbarTitleDisplayMode(.inline).onDisappear {
                runner.cancel()
                resetCopyTask?.cancel()
                resetCopyTask = nil
            }
    }
    private var controlSection: some View {
        Section {
            if runner.isRunning {
                VStack(alignment: .leading, spacing: 10) {
                    ProgressView(value: Double(runner.completedSteps), total: Double(max(runner.totalSteps, 1)))
                    HStack {
                        Text(runner.currentStepTitle).font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(runner.completedSteps)/\(runner.totalSteps)").font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 4)
                Button(role: .destructive) {
                    runner.cancel()
                } label: {
                    Label("取消自测", systemImage: "stop.circle")
                }
            } else {
                Button {
                    didCopyReport = false
                    runner.start(
                        api: dependencies.api, libraryStore: libraryStore, sessionStore: dependencies.sessionStore,
                        scrollBenchmark: scrollBenchmark)
                } label: {
                    Label(runner.report == nil ? "开始一键性能自测" : "重新运行性能自测", systemImage: "play.circle.fill").font(
                        .headline)
                }.accessibilityIdentifier("mine.diagnostics.performanceSelfTest.run")
            }
            if let report = runner.report {
                Button {
                    copyReport(report)
                } label: {
                    Label(
                        didCopyReport ? "已复制测试报告" : "一键复制测试报告",
                        systemImage: didCopyReport ? "checkmark.circle.fill" : "doc.on.doc.fill"
                    ).font(.headline)
                }.accessibilityIdentifier("mine.diagnostics.performanceSelfTest.copyTop")
            }
        } header: {
            Text("自动验收")
        } footer: {
            Text(
                "约 5–7 秒自动完成 13 项验收：冷启写盘与懒解码、快照隔离、动态模型缓存、图片缓存与格式化基准、卡顿探针门控、真实推荐/动态/评论接口耗时、2 秒高刷滚动帧率采样、CDN .webp 缩略图省流、冷启预热交接与评论 0ms 策略、首页冷启快照秒开与防跳动、CDN 防 PCDN/Akamai 签名与 256KB 吞吐实测、默认解码顺序与 AV1 硬解门控，以及冷启/播放日志脱敏摘要。所有写入项均使用隔离临时域，不影响真实配置；报告不含 Cookie、Token 或视频标题。"
            )
        }
    }
    private var resultsSection: some View {
        Section("检查明细（\(runner.checks.count)/\(runner.totalSteps)）") {
            ForEach(runner.checks) { check in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: check.status.systemImage).foregroundStyle(statusColor(check.status))
                        Text(check.title).font(.subheadline.weight(.semibold))
                        Spacer(minLength: 6)
                        Text(PerformanceAcceptanceReport.formatMs(check.elapsedMilliseconds)).font(
                            .caption.monospacedDigit()
                        ).foregroundStyle(.secondary)
                    }
                    Text(check.summary).font(.caption).foregroundStyle(.secondary).fixedSize(
                        horizontal: false, vertical: true)
                    if !check.metrics.isEmpty {
                        Text(check.metrics.map { "\($0.key)=\($0.value)" }.joined(separator: " · ")).font(
                            .caption2.monospaced()
                        ).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(.vertical, 2)
            }
        }
    }
    private func copyReport(_ report: PerformanceAcceptanceReport) {
        UIPasteboard.general.string = report.formattedMarkdownReport()
        Haptics.success()
        didCopyReport = true
        resetCopyTask?.cancel()
        resetCopyTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if !Task.isCancelled { didCopyReport = false }
        }
    }
    private func statusColor(_ status: PerformanceAcceptanceCheckStatus) -> Color {
        switch status {
        case .pass: .green
        case .warn: .orange
        case .fail: .red
        case .skipped: .secondary
        }
    }
}

private struct PerformanceAcceptanceScrollTrackRepresentable: UIViewRepresentable {
    let controller: PerformanceAcceptanceScrollBenchmarkController
    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.backgroundColor = .secondarySystemGroupedBackground
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = true
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -8),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -16),
        ])
        for row in 0..<24 {
            let rowStack = UIStackView()
            rowStack.axis = .horizontal
            rowStack.distribution = .fillEqually
            rowStack.spacing = 8
            for col in 0..<2 {
                let card = UIView()
                card.backgroundColor = .tertiarySystemFill
                card.layer.cornerRadius = 10
                card.layer.cornerCurve = .continuous
                card.heightAnchor.constraint(equalToConstant: 44).isActive = true
                let label = UILabel()
                label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
                label.textColor = .secondaryLabel
                label.text = "滚动帧率采样卡片 #\(row * 2 + col + 1)"
                label.translatesAutoresizingMaskIntoConstraints = false
                card.addSubview(label)
                NSLayoutConstraint.activate([
                    label.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
                    label.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
                    label.centerYAnchor.constraint(equalTo: card.centerYAnchor),
                ])
                rowStack.addArrangedSubview(card)
            }
            stack.addArrangedSubview(rowStack)
        }
        controller.scrollView = scrollView
        return scrollView
    }
    func updateUIView(_ uiView: UIScrollView, context: Context) { controller.scrollView = uiView }
}
