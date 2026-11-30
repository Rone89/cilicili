import Combine
import Foundation
import QuartzCore
import UIKit

nonisolated enum PerformanceAcceptanceCheckStatus: String, Sendable {
    case pass = "PASS"
    case warn = "WARN"
    case fail = "FAIL"
    case skipped = "SKIP"

    var badgeText: String {
        "[\(rawValue)]"
    }

    var systemImage: String {
        switch self {
        case .pass:
            return "checkmark.circle.fill"
        case .warn:
            return "exclamationmark.triangle.fill"
        case .fail:
            return "xmark.octagon.fill"
        case .skipped:
            return "minus.circle.fill"
        }
    }
}

nonisolated struct PerformanceAcceptanceMetric: Equatable, Sendable {
    let key: String
    let value: String
}

nonisolated struct PerformanceAcceptanceCheckResult: Identifiable, Equatable, Sendable {
    let id: String
    let category: String
    let title: String
    let status: PerformanceAcceptanceCheckStatus
    let elapsedMilliseconds: Double
    let summary: String
    let metrics: [PerformanceAcceptanceMetric]
}

nonisolated struct PerformanceAcceptanceScrollSample: Equatable, Sendable {
    let durationSeconds: Double
    let frameCount: Int
    let averageFPS: Double
    let averageFrameMilliseconds: Double
    let p95FrameMilliseconds: Double
    let maxFrameMilliseconds: Double
    let hitchCount: Int
    let maxScreenFPS: Int
}

nonisolated struct PerformanceAcceptanceLogSummary: Equatable, Sendable {
    let fileExists: Bool
    let fileSizeKilobytes: Double
    let inspectedLineCount: Int
    let hitchEventCount: Int
    let api400Count: Int
    let webpageHedgeTotalCount: Int
    let webpageHedgeBeforeStartCancelCount: Int
    let recentFirstFrameLines: [String]
}

nonisolated struct PerformanceAcceptanceReport: Equatable, Sendable {
    let generatedAt: Date
    let appVersion: String
    let buildNumber: String
    let deviceModel: String
    let osVersion: String
    let networkClass: String
    let thermalState: String
    let isLowPowerMode: Bool
    let force120HzEnabled: Bool
    let performanceOverlayEnabled: Bool
    let remoteImageDiagnosticsEnabled: Bool
    let isLoggedIn: Bool
    let totalElapsedMilliseconds: Double
    let checks: [PerformanceAcceptanceCheckResult]
    let startupBaselineLines: [String]
    let playerLogSummary: PerformanceAcceptanceLogSummary

    var passCount: Int { checks.filter { $0.status == .pass }.count }
    var warnCount: Int { checks.filter { $0.status == .warn }.count }
    var failCount: Int { checks.filter { $0.status == .fail }.count }
    var skippedCount: Int { checks.filter { $0.status == .skipped }.count }

    func formattedMarkdownReport() -> String {
        var lines: [String] = []
        lines.append("# cilicili 真机性能验收报告")
        lines.append("")
        lines.append("- 生成时间：\(PlayerDiagnosticsTimestampFormatter.iso8601UTCString(for: generatedAt))")
        lines.append("- 应用版本：\(appVersion) (\(buildNumber))")
        lines.append("- 设备环境：\(deviceModel) / iOS \(osVersion)")
        lines.append(
            "- 运行状态：网络=\(networkClass) · 温控=\(thermalState) · 低电量=\(isLowPowerMode ? "开" : "关") · 登录=\(isLoggedIn ? "已登录" : "游客")"
        )
        lines.append(
            "- 诊断开关：120Hz滚动=\(force120HzEnabled ? "开" : "关") · 播放性能浮层=\(performanceOverlayEnabled ? "开" : "关") · 图片诊断=\(remoteImageDiagnosticsEnabled ? "开" : "关")"
        )
        lines.append(
            "- 验收汇总：PASS \(passCount) / WARN \(warnCount) / FAIL \(failCount) / SKIP \(skippedCount) · 总耗时 \(Self.formatMs(totalElapsedMilliseconds))"
        )
        lines.append("")
        lines.append("## 自动化检查项")
        for (index, check) in checks.enumerated() {
            lines.append(
                "\(index + 1). \(check.status.badgeText) **\(check.title)**（\(check.category) · \(Self.formatMs(check.elapsedMilliseconds))）：\(check.summary)"
            )
            if !check.metrics.isEmpty {
                let metricLine = check.metrics.map { "\($0.key)=\($0.value)" }.joined(separator: " | ")
                lines.append("   - \(metricLine)")
            }
        }

        lines.append("")
        lines.append("## 冷启历史基线（最近启动）")
        if startupBaselineLines.isEmpty {
            lines.append("- 暂无冷启基线记录")
        } else {
            for item in startupBaselineLines {
                lines.append("- \(item)")
            }
        }

        lines.append("")
        lines.append("## 播放器日志脱敏摘要（尾部采样）")
        if playerLogSummary.fileExists {
            lines.append(
                "- 日志大小：\(String(format: "%.1f KB", playerLogSummary.fileSizeKilobytes))（采样尾部 \(playerLogSummary.inspectedLineCount) 行）"
            )
            lines.append(
                "- 异常计数：hdrPlaybackHitch=\(playerLogSummary.hitchEventCount) · api-400=\(playerLogSummary.api400Count) · webpageHedge(beforeStartCancel/total)=\(playerLogSummary.webpageHedgeBeforeStartCancelCount)/\(playerLogSummary.webpageHedgeTotalCount)"
            )
            if playerLogSummary.recentFirstFrameLines.isEmpty {
                lines.append("- 最近首帧样本：暂无")
            } else {
                for sample in playerLogSummary.recentFirstFrameLines {
                    lines.append("- 首帧样本：\(sample)")
                }
            }
        } else {
            lines.append("- 尚未生成 player-diagnostics.log")
        }
        return lines.joined(separator: "\n")
    }

    static func formatMs(_ ms: Double) -> String {
        if ms >= 1_000 {
            return String(format: "%.2fs", ms / 1_000)
        }
        if ms >= 10 {
            return String(format: "%.1fms", ms)
        }
        return String(format: "%.2fms", ms)
    }
}

nonisolated enum PerformanceAcceptancePlayerLogAnalyzer {
    static func analyzeTail(fileURL: URL, maxTailBytes: Int = 256 * 1024, maxLines: Int = 300) -> PerformanceAcceptanceLogSummary {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
            let sizeNumber = attrs[.size] as? NSNumber
        else {
            return PerformanceAcceptanceLogSummary(
                fileExists: false,
                fileSizeKilobytes: 0,
                inspectedLineCount: 0,
                hitchEventCount: 0,
                api400Count: 0,
                webpageHedgeTotalCount: 0,
                webpageHedgeBeforeStartCancelCount: 0,
                recentFirstFrameLines: []
            )
        }

        let totalBytes = sizeNumber.intValue
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return PerformanceAcceptanceLogSummary(
                fileExists: true,
                fileSizeKilobytes: Double(totalBytes) / 1024.0,
                inspectedLineCount: 0,
                hitchEventCount: 0,
                api400Count: 0,
                webpageHedgeTotalCount: 0,
                webpageHedgeBeforeStartCancelCount: 0,
                recentFirstFrameLines: []
            )
        }
        defer { try? handle.close() }

        let readOffset = max(0, totalBytes - maxTailBytes)
        if readOffset > 0 {
            try? handle.seek(toOffset: UInt64(readOffset))
        }
        let tailData = (try? handle.readToEnd()) ?? Data()
        let text = String(decoding: tailData, as: UTF8.self)
        var rawLines = text.split(whereSeparator: \.isNewline).map(String.init)
        if readOffset > 0, !rawLines.isEmpty {
            rawLines.removeFirst()
        }
        let sampledLines = Array(rawLines.suffix(maxLines))
        return analyze(lines: sampledLines, fileSizeBytes: totalBytes)
    }

    static func analyze(lines: [String], fileSizeBytes: Int) -> PerformanceAcceptanceLogSummary {
        var hitchCount = 0
        var api400Count = 0
        var hedgeTotal = 0
        var hedgeBeforeStartCancel = 0
        var firstFrameSamples: [String] = []

        for line in lines {
            if line.contains("hdrPlaybackHitch") {
                hitchCount += 1
            }
            if line.contains("reason=api-400") {
                api400Count += 1
            }
            if line.contains("piliPlusWebpageHedge") || line.contains("webpageHedge") {
                hedgeTotal += 1
                if line.contains("beforeStart") {
                    hedgeBeforeStartCancel += 1
                }
            }
            if line.contains("[首帧]")
                || (line.contains("[首帧分段]") && line.contains("firstFrame="))
                || line.contains("firstFrameMs=")
                || line.contains("firstFrame=")
            {
                let scrubbed = scrubLine(line)
                if !scrubbed.isEmpty {
                    firstFrameSamples.append(scrubbed)
                }
            }
        }

        return PerformanceAcceptanceLogSummary(
            fileExists: true,
            fileSizeKilobytes: Double(fileSizeBytes) / 1024.0,
            inspectedLineCount: lines.count,
            hitchEventCount: hitchCount,
            api400Count: api400Count,
            webpageHedgeTotalCount: hedgeTotal,
            webpageHedgeBeforeStartCancelCount: hedgeBeforeStartCancel,
            recentFirstFrameLines: Array(firstFrameSamples.suffix(5))
        )
    }

    /// Keep only safe timing/metric key-value tokens; strip titles, URLs, and credentials.
    private static func scrubLine(_ line: String) -> String {
        let allowedPrefixes = [
            "detail=", "playurl=", "playURLMs=", "prepare=", "prepareMs=",
            "firstFrame=", "firstFrameMs=", "elapsed=", "elapsedMs=",
            "renditions=", "renditionsMs=", "resume=", "time=",
            "q=", "targetQ=", "quality=", "codec=", "cdn=", "network=", "net=",
            "source=", "stage=", "range=", "fps=", "p95Ms=", "hitches=", "reuse=", "proto=",
        ]
        let tokens = line.split(separator: " ")
        var kept: [String] = []
        if let first = tokens.first, first.hasPrefix("20") {
            kept.append(String(first))
        }
        for token in tokens {
            let text = String(token)
            if allowedPrefixes.contains(where: { text.hasPrefix($0) }) {
                kept.append(text)
            }
        }
        guard kept.count > 1 else {
            return ""
        }
        return kept.joined(separator: " ")
    }
}

@MainActor
final class PerformanceAcceptanceScrollBenchmarkController: ObservableObject {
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
            minimum: min(60, maxFPSFloat),
            maximum: maxFPSFloat,
            preferred: maxFPSFloat
        )
        link.add(to: .main, forMode: .common)
        displayLink = link
        defer {
            displayLink?.invalidate()
            displayLink = nil
            scrollView.setContentOffset(.zero, animated: false)
        }

        let start = CACurrentMediaTime()
        let sleepNanoseconds = UInt64(max(durationSeconds, 0.2) * 1_000_000_000)
        try? await Task.sleep(nanoseconds: sleepNanoseconds)

        let elapsed = max(CACurrentMediaTime() - start, 0.001)
        let sorted = intervals.sorted()
        let count = sorted.count
        let avgMs = count > 0 ? (sorted.reduce(0, +) / Double(count)) * 1_000 : 0
        let p95Ms = count > 0 ? sorted[min(count - 1, Int(Double(count) * 0.95))] * 1_000 : 0
        let maxMs = (sorted.last ?? 0) * 1_000
        let hitchThreshold = max(targetSeconds * 2.1, 0.018)
        let hitches = sorted.filter { $0 > hitchThreshold }.count
        let avgFPS = Double(count) / elapsed

        return PerformanceAcceptanceScrollSample(
            durationSeconds: elapsed,
            frameCount: count,
            averageFPS: avgFPS,
            averageFrameMilliseconds: avgMs,
            p95FrameMilliseconds: p95Ms,
            maxFrameMilliseconds: maxMs,
            hitchCount: hitches,
            maxScreenFPS: maxScreenFPS
        )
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

@MainActor
final class PerformanceAcceptanceSelfTestRunner: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var currentStepTitle: String = ""
    @Published private(set) var completedSteps: Int = 0
    @Published private(set) var totalSteps: Int = 13
    @Published private(set) var checks: [PerformanceAcceptanceCheckResult] = []
    @Published private(set) var report: PerformanceAcceptanceReport?

    private var runTask: Task<Void, Never>?

    func start(
        api: BiliAPIClient,
        libraryStore: LibraryStore,
        sessionStore: SessionStore,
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

            @MainActor
            func appendResult(_ result: PerformanceAcceptanceCheckResult) {
                collected.append(result)
                self.checks = collected
                self.completedSteps = collected.count
            }

            // 1. Cold-start storage & lazy decode
            self.currentStepTitle = "1/13 检测冷启写盘与播放进度懒解码"
            appendResult(Self.runLibraryColdStartCheck())
            if Task.isCancelled { self.finishCancelled(); return }

            // 2. Runtime snapshot isolation
            self.currentStepTitle = "2/13 检测全局与动态设置快照隔离"
            appendResult(await Self.runRuntimeSnapshotIsolationCheck())
            if Task.isCancelled { self.finishCancelled(); return }

            // 3. DynamicFeedCellStore & Waterfall planner benchmark
            self.currentStepTitle = "3/13 运行动态流模型缓存与瀑布流排布基准"
            appendResult(Self.runDynamicCellStoreBenchmark())
            if Task.isCancelled { self.finishCancelled(); return }

            // 4. Image display cache hot path & BiliFormatters benchmark
            self.currentStepTitle = "4/13 运行图片显示缓存与日期格式化基准"
            appendResult(await Self.runImageCacheAndFormatterBenchmark())
            if Task.isCancelled { self.finishCancelled(); return }

            // 5. PlaybackHitchMonitor gate verification
            self.currentStepTitle = "5/13 校验卡顿探针门控与闲置状态"
            appendResult(Self.runHitchMonitorGateCheck(libraryStore: libraryStore))
            if Task.isCancelled { self.finishCancelled(); return }

            // 6. Live Home & Dynamic feed latency
            self.currentStepTitle = "6/13 实测首页推荐与动态首屏耗时"
            let (feedCheck, sampleAID, sampleCoverURL) = await Self.runLiveFeedsCheck(
                api: api,
                isLoggedIn: sessionStore.isLoggedIn
            )
            appendResult(feedCheck)
            if Task.isCancelled { self.finishCancelled(); return }

            // 7. Live Comments initial + pagination check
            self.currentStepTitle = "7/13 实测评论首屏与第 2 页分页耗时"
            appendResult(await Self.runLiveCommentsCheck(api: api, sampleAID: sampleAID))
            if Task.isCancelled { self.finishCancelled(); return }

            // 8. Real-device 120Hz scroll FPS sampling
            self.currentStepTitle = "8/13 运行 2 秒真机高刷滚动帧率采样"
            appendResult(await Self.runScrollFPSCheck(scrollBenchmark: scrollBenchmark))
            if Task.isCancelled { self.finishCancelled(); return }

            // 9. CDN .webp thumbnail byte savings & waterfall prefetch alignment
            self.currentStepTitle = "9/13 实测 CDN .webp 缩略图降流量与预取对齐"
            appendResult(await Self.runCDNThumbnailSavingsCheck(sampleCoverURLString: sampleCoverURL))
            if Task.isCancelled { self.finishCancelled(); return }

            // 10. Cold-start recommend handoff, deferred /nav, and post-first-frame comment delay
            self.currentStepTitle = "10/13 实测冷启预热交接与首帧评论 0ms 策略"
            appendResult(
                await Self.runLoadingAccelerationCheck(
                    api: api,
                    libraryStore: libraryStore
                )
            )
            if Task.isCancelled { self.finishCancelled(); return }

            // 11. Home cold-start instant snapshot restore & scroll-safe banner staging
            self.currentStepTitle = "11/13 校验首页冷启快照秒开与防跳动胶囊"
            appendResult(
                await Self.runHomeColdStartSnapshotCheck(
                    libraryStore: libraryStore,
                    sessionStore: sessionStore
                )
            )
            if Task.isCancelled { self.finishCancelled(); return }

            // 12. CDN PCDN avoidance, Akamai signature preservation & real throughput
            self.currentStepTitle = "12/13 校验 CDN 防 PCDN / Akamai 签名与吞吐测速"
            appendResult(
                await Self.runCDNRoutingAndThroughputCheck(
                    api: api,
                    libraryStore: libraryStore
                )
            )
            if Task.isCancelled { self.finishCancelled(); return }

            // 13. Default video codec order (AV1 -> HEVC -> H.264) & hardware gate
            self.currentStepTitle = "13/13 校验默认解码顺序与 AV1 硬解门控"
            appendResult(Self.runVideoCodecDefaultAndAV1GateCheck(libraryStore: libraryStore))
            if Task.isCancelled { self.finishCancelled(); return }

            self.currentStepTitle = "汇总冷启历史与播放器日志..."
            let startupLines = Self.formatStartupBaselineLines()
            let logSummary = await Task.detached(priority: .utility) {
                guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
                    return PerformanceAcceptanceLogSummary(
                        fileExists: false,
                        fileSizeKilobytes: 0,
                        inspectedLineCount: 0,
                        hitchEventCount: 0,
                        api400Count: 0,
                        webpageHedgeTotalCount: 0,
                        webpageHedgeBeforeStartCancelCount: 0,
                        recentFirstFrameLines: []
                    )
                }
                return PerformanceAcceptancePlayerLogAnalyzer.analyzeTail(
                    fileURL: dir.appendingPathComponent("player-diagnostics.log")
                )
            }.value

            let env = PlaybackEnvironment.current
            let bundle = Bundle.main
            let appVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
            let buildNumber = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
            let totalMs = (CACurrentMediaTime() - startedAt) * 1_000

            self.report = PerformanceAcceptanceReport(
                generatedAt: Date(),
                appVersion: appVersion,
                buildNumber: buildNumber,
                deviceModel: Self.hardwareModelIdentifier(),
                osVersion: UIDevice.current.systemVersion,
                networkClass: Self.networkLabel(env.networkClass),
                thermalState: Self.thermalLabel(ProcessInfo.processInfo.thermalState),
                isLowPowerMode: env.isLowPowerModeEnabled,
                force120HzEnabled: libraryStore.force120HzScrollingEnabled,
                performanceOverlayEnabled: libraryStore.playerPerformanceOverlayEnabled,
                remoteImageDiagnosticsEnabled: libraryStore.remoteImageDiagnosticsEnabled,
                isLoggedIn: sessionStore.isLoggedIn,
                totalElapsedMilliseconds: totalMs,
                checks: collected,
                startupBaselineLines: startupLines,
                playerLogSummary: logSummary
            )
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

    // MARK: - Individual Checks

    static func runLibraryColdStartCheck() -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        let suiteName = "cc.bili.selfTest.coldStart.\(UUID().uuidString)"
        guard let defaults = AcceptanceWriteTrackingUserDefaults(suiteName: suiteName) else {
            return PerformanceAcceptanceCheckResult(
                id: "storage_cold_start",
                category: "冷启存储",
                title: "LibraryStore 冷启零写盘与懒解码",
                status: .fail,
                elapsedMilliseconds: 0,
                summary: "无法创建临时 UserDefaults suite",
                metrics: []
            )
        }
        defer {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
        defaults.removePersistentDomain(forName: suiteName)

        // Seed 60 playback progress entries and settle one-time migrations.
        _ = LibraryStore(userDefaults: defaults)
        var seeded: [String: StoredPlaybackProgress] = [:]
        for idx in 0..<60 {
            let bvid = String(format: "BV1selfTest%02d", idx)
            seeded[bvid] = StoredPlaybackProgress(
                bvid: bvid,
                cid: 1000 + idx,
                playbackTime: 120 + Double(idx),
                playbackDuration: 600,
                updatedAt: Date()
            )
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
            bvid: "BV1selfTest00",
            aid: 1000,
            title: "Probe",
            pic: nil,
            desc: nil,
            duration: 600,
            pubdate: nil,
            owner: nil,
            stat: nil,
            cid: 1000,
            pages: nil,
            dimension: nil
        )
        let lazyStart = CACurrentMediaTime()
        let resume = coldStore.localPlaybackResumeTime(for: probeVideo, cid: 1000, duration: 600)
        let lazyMs = (CACurrentMediaTime() - lazyStart) * 1_000
        let decodedAfterAccess = coldStore.hasDecodedPlaybackProgress

        let passed = writes == 0 && removes == 0 && !decodedOnInit && decodedAfterAccess && resume == 120
        let elapsedMs = (CACurrentMediaTime() - started) * 1_000
        return PerformanceAcceptanceCheckResult(
            id: "storage_cold_start",
            category: "冷启存储",
            title: "LibraryStore 冷启零写盘与懒解码",
            status: passed ? .pass : .fail,
            elapsedMilliseconds: elapsedMs,
            summary: passed
                ? "二次冷启 0 写盘 0 删键，60 条播放进度成功延后至首访解码"
                : "冷启存在冗余写入或懒解码异常（writes=\(writes), removes=\(removes)）",
            metrics: [
                .init(key: "coldInit", value: PerformanceAcceptanceReport.formatMs(initMs)),
                .init(key: "lazyDecode60", value: PerformanceAcceptanceReport.formatMs(lazyMs)),
                .init(key: "writes", value: "\(writes)"),
                .init(key: "removes", value: "\(removes)"),
                .init(key: "eagerDecode", value: decodedOnInit ? "true" : "false"),
            ]
        )
    }

    static func runRuntimeSnapshotIsolationCheck() async -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        let suiteName = "cc.bili.selfTest.snapshot.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return PerformanceAcceptanceCheckResult(
                id: "snapshot_isolation",
                category: "降重绘",
                title: "Root / Dynamic 快照订阅隔离",
                status: .fail,
                elapsedMilliseconds: 0,
                summary: "无法创建临时 UserDefaults",
                metrics: []
            )
        }
        defer {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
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

        // Unrelated changes
        store.setPreferredVideoQuality(80)
        store.setDanmakuEnabled(!store.danmakuEnabled)
        try? await Task.sleep(nanoseconds: 40_000_000)
        let spuriousRoot = rootPulses
        let spuriousDynamic = dynamicPulses

        // Targeted changes
        _ = store.setAppTintColorHex("#007AFF")
        let nextLayout: DynamicFeedLayoutMode = store.dynamicFeedLayoutMode == .waterfall ? .list : .waterfall
        store.setDynamicFeedLayoutMode(nextLayout)
        try? await Task.sleep(nanoseconds: 40_000_000)

        let targetedRoot = rootPulses - spuriousRoot
        let targetedDynamic = dynamicPulses - spuriousDynamic
        let passed = spuriousRoot == 0 && spuriousDynamic == 0 && targetedRoot == 1 && targetedDynamic == 1
        let elapsedMs = (CACurrentMediaTime() - started) * 1_000
        return PerformanceAcceptanceCheckResult(
            id: "snapshot_isolation",
            category: "降重绘",
            title: "Root / Dynamic 快照订阅隔离",
            status: passed ? .pass : .fail,
            elapsedMilliseconds: elapsedMs,
            summary: passed
                ? "无关配置变更零扩散（0/0），关联偏好变更精确触发（1/1）"
                : "快照隔离不符合预期（spurious=\(spuriousRoot)/\(spuriousDynamic), targeted=\(targetedRoot)/\(targetedDynamic)）",
            metrics: [
                .init(key: "spuriousRoot", value: "\(spuriousRoot)"),
                .init(key: "spuriousDynamic", value: "\(spuriousDynamic)"),
                .init(key: "targetedRoot", value: "\(targetedRoot)"),
                .init(key: "targetedDynamic", value: "\(targetedDynamic)"),
            ]
        )
    }

    static func runDynamicCellStoreBenchmark() -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        do {
            let page1 = try (0..<30).map { idx in
                try makeSyntheticDynamicItem(
                    id: "self-dyn-\(idx)",
                    text: idx % 3 == 0 ? "短文本动态 \(idx)" : "多图文动态性能基准样本 \(idx) 用于校验复用和瀑布流稳定性",
                    width: idx % 3 == 0 ? nil : (idx % 2 == 0 ? 800 : 1200),
                    height: idx % 3 == 0 ? nil : (idx % 2 == 0 ? 1200 : 800)
                )
            }
            let page2 = try (30..<60).map { idx in
                try makeSyntheticDynamicItem(
                    id: "self-dyn-\(idx)",
                    text: "第二页动态 \(idx)",
                    width: idx % 2 == 0 ? 900 : 1280,
                    height: idx % 2 == 0 ? 1100 : 720
                )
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
            for (cIdx, col) in cols1.enumerated() {
                for cell in col { initialColumnByID[cell.id] = cIdx }
            }

            let tPlan2 = CACurrentMediaTime()
            let cols2 = planner.columns(for: cellsPage2, columnCount: 2, cardWidth: 185)
            let plan2Ms = (CACurrentMediaTime() - tPlan2) * 1_000

            var shiftedCount = 0
            for (cIdx, col) in cols2.enumerated() {
                for cell in col {
                    if let expected = initialColumnByID[cell.id], expected != cIdx {
                        shiftedCount += 1
                    }
                }
            }

            let passed = cellStore.buildCount == 60 && cellStore.reuseCount == 30 && shiftedCount == 0
            let elapsedMs = (CACurrentMediaTime() - started) * 1_000
            return PerformanceAcceptanceCheckResult(
                id: "dynamic_cell_store",
                category: "动态缓存",
                title: "DynamicFeedCellStore 复用与瀑布流排布（60 条）",
                status: passed ? .pass : .fail,
                elapsedMilliseconds: elapsedMs,
                summary: passed
                    ? "翻页 30/30 全部命中复用，瀑布流 60 条排布零跳列"
                    : "缓存复用或瀑布流列稳定异常（reuse=\(cellStore.reuseCount), shifted=\(shiftedCount)）",
                metrics: [
                    .init(key: "page1Build30", value: PerformanceAcceptanceReport.formatMs(page1BuildMs)),
                    .init(key: "page2Append30", value: PerformanceAcceptanceReport.formatMs(page2UpdateMs)),
                    .init(key: "reused", value: "\(cellStore.reuseCount)/30"),
                    .init(key: "waterfallPlan60", value: PerformanceAcceptanceReport.formatMs(plan1Ms + plan2Ms)),
                    .init(key: "columnShifts", value: "\(shiftedCount)"),
                ]
            )
        } catch {
            return PerformanceAcceptanceCheckResult(
                id: "dynamic_cell_store",
                category: "动态缓存",
                title: "DynamicFeedCellStore 复用与瀑布流排布（60 条）",
                status: .fail,
                elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                summary: "样本构造失败：\(error.localizedDescription)",
                metrics: []
            )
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
        for _ in 0..<500 {
            if displayCache.image(for: benchKey) != nil {
                cacheHits += 1
            }
        }
        let cacheMs = (CACurrentMediaTime() - cacheStart) * 1_000
        let perLookupUs = (cacheMs * 1_000) / 500.0

        // Formatters 1,000x sequential + concurrent safety check
        let fmtStart = CACurrentMediaTime()
        let baseTimestamp = Int(Date().timeIntervalSince1970) - 86_400 * 400
        let sampleDate = Date(timeIntervalSince1970: TimeInterval(baseTimestamp))
        var fmtValid = true
        for offset in 0..<334 {
            let ts = baseTimestamp + offset * 60
            if BiliFormatters.relativeTime(ts).isEmpty || BiliFormatters.publishDate(ts).isEmpty {
                fmtValid = false
            }
            if BiliFormatters.accountMessageDateTime(sampleDate) == nil {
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
            for await ok in group {
                allOK = allOK && ok
            }
            return allOK
        }

        let displayStats = displayCache.statistics()
        let remoteStats = await RemoteImageCache.shared.statistics()
        let passed = cacheHits == 500 && fmtValid && concurrentOK
        let elapsedMs = (CACurrentMediaTime() - started) * 1_000
        return PerformanceAcceptanceCheckResult(
            id: "image_cache_and_formatters",
            category: "缓存与格式化",
            title: "图片显示缓存热路径与 BiliFormatters 并发基准",
            status: passed ? .pass : .fail,
            elapsedMilliseconds: elapsedMs,
            summary: passed
                ? "500 次显示缓存查表 \(PerformanceAcceptanceReport.formatMs(cacheMs))，1000 次日期格式化 \(PerformanceAcceptanceReport.formatMs(fmtMs)) 且并发安全"
                : "缓存命中或格式化并发校验未通过",
            metrics: [
                .init(key: "displayCache500", value: PerformanceAcceptanceReport.formatMs(cacheMs)),
                .init(key: "perLookup", value: String(format: "%.2fµs", perLookupUs)),
                .init(key: "formatters1000", value: PerformanceAcceptanceReport.formatMs(fmtMs)),
                .init(key: "sessionDisplayHit/Miss", value: "\(displayStats.hits)/\(displayStats.misses)"),
                .init(key: "remoteMemEntries", value: "\(remoteStats.memoryEntryCount)"),
                .init(key: "remoteDisk", value: ResourceCacheByteFormatter.bytes(remoteStats.diskUsage)),
            ]
        )
    }

    static func runHitchMonitorGateCheck(libraryStore: LibraryStore) -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        let overlayEnabled = libraryStore.playerPerformanceOverlayEnabled
        let selfTestFlag = PlaybackHitchSelfTest.isRequested
        let expectedShouldMonitor = PlaybackHitchMonitor.shouldMonitor(
            isPerformanceOverlayEnabled: overlayEnabled,
            isSelfTestRequested: selfTestFlag
        )
        let isActiveNow = PlaybackHitchMonitor.shared.isMonitoringActive
        let status: PerformanceAcceptanceCheckStatus
        let summary: String
        if !expectedShouldMonitor && !isActiveNow {
            status = .pass
            summary = "性能浮层关闭时探针门控为 false 且未挂载主线程 CADisplayLink"
        } else if expectedShouldMonitor {
            status = .warn
            summary = "当前手动开启了“播放性能诊断浮层”，探针门控按预期为 true（日常使用建议关闭）"
        } else {
            status = .fail
            summary = "性能浮层已关闭，但 PlaybackHitchMonitor 仍处于活跃状态"
        }
        return PerformanceAcceptanceCheckResult(
            id: "hitch_monitor_gate",
            category: "播放功耗",
            title: "PlaybackHitchMonitor 门控检查",
            status: status,
            elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
            summary: summary,
            metrics: [
                .init(key: "overlayEnabled", value: overlayEnabled ? "true" : "false"),
                .init(key: "shouldMonitor", value: expectedShouldMonitor ? "true" : "false"),
                .init(key: "isActiveNow", value: isActiveNow ? "true" : "false"),
            ]
        )
    }

    static func runLiveFeedsCheck(
        api: BiliAPIClient,
        isLoggedIn: Bool
    ) async -> (PerformanceAcceptanceCheckResult, Int?, String?) {
        let started = CACurrentMediaTime()
        var metrics: [PerformanceAcceptanceMetric] = []
        var sampleAID: Int?
        var sampleCoverURL: String?
        var homeCount = 0
        var homeError: String?

        let homeStart = CACurrentMediaTime()
        do {
            let videos = try await api.fetchRecommendFeed(freshIndex: 0, limit: 12)
            let homeMs = (CACurrentMediaTime() - homeStart) * 1_000
            homeCount = videos.count
            sampleAID = videos.compactMap(\.aid).first(where: { $0 > 0 })
            let normalizedPics = videos.compactMap { $0.pic?.normalizedBiliURL() }.filter { !$0.isEmpty }
            sampleCoverURL = normalizedPics.first(where: { $0.contains("hdslb.com") }) ?? normalizedPics.first
            metrics.append(.init(key: "homeRTT", value: PerformanceAcceptanceReport.formatMs(homeMs)))
            metrics.append(.init(key: "homeItems", value: "\(videos.count)"))
        } catch {
            homeError = error.localizedDescription
            metrics.append(.init(key: "homeError", value: error.localizedDescription))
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
                metrics.append(.init(key: "dynamicRTT", value: PerformanceAcceptanceReport.formatMs(dynMs)))
                metrics.append(.init(key: "dynamicItems", value: "\(cells.count)"))
                metrics.append(.init(key: "dynamicModelBuild", value: PerformanceAcceptanceReport.formatMs(buildMs)))
            } catch {
                dynamicError = error.localizedDescription
                metrics.append(.init(key: "dynamicError", value: error.localizedDescription))
            }
        } else {
            metrics.append(.init(key: "dynamic", value: "游客态跳过"))
        }

        let status: PerformanceAcceptanceCheckStatus
        let summary: String
        if homeError != nil {
            status = .fail
            summary = "首页推荐实测失败：\(homeError ?? "-")"
        } else if let dynamicError {
            status = .warn
            summary = "首页推荐成功（\(homeCount) 条），动态首屏异常：\(dynamicError)"
        } else {
            status = .pass
            summary = isLoggedIn
                ? "首页推荐（\(homeCount) 条）与动态首屏真实接口均加载正常"
                : "首页推荐真实接口加载正常（\(homeCount) 条；未登录跳过动态）"
        }

        let result = PerformanceAcceptanceCheckResult(
            id: "live_home_and_dynamic",
            category: "真实接口",
            title: "首页推荐与动态首屏实测",
            status: status,
            elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
            summary: summary,
            metrics: metrics
        )
        return (result, sampleAID, sampleCoverURL)
    }

    static func runLiveCommentsCheck(
        api: BiliAPIClient,
        sampleAID: Int?
    ) async -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        let targetAID = sampleAID ?? 170001
        let canUseGrpc = await api.canUseCommentsGrpcChannel()
        let channelLabel = canUseGrpc ? "gRPC" : "Web"
        var metrics: [PerformanceAcceptanceMetric] = [
            .init(key: "channel", value: channelLabel),
            .init(key: "sampleAID", value: "\(targetAID)"),
        ]

        do {
            let p1Start = CACurrentMediaTime()
            let page1 = try await api.fetchComments(aid: targetAID, cursor: "", sort: .hot)
            let p1Ms = (CACurrentMediaTime() - p1Start) * 1_000
            let page1Count = page1.replies?.count ?? 0
            metrics.append(.init(key: "page1RTT", value: PerformanceAcceptanceReport.formatMs(p1Ms)))
            metrics.append(.init(key: "page1Count", value: "\(page1Count)"))

            if page1.cursor?.isEnd != true,
                let nextCursor = page1.cursor?.effectiveNext
            {
                let p2Start = CACurrentMediaTime()
                let page2 = try await api.fetchComments(aid: targetAID, cursor: nextCursor, sort: .hot)
                let p2Ms = (CACurrentMediaTime() - p2Start) * 1_000
                let page2Count = page2.replies?.count ?? 0
                metrics.append(.init(key: "page2RTT", value: PerformanceAcceptanceReport.formatMs(p2Ms)))
                metrics.append(.init(key: "page2Count", value: "\(page2Count)"))
                return PerformanceAcceptanceCheckResult(
                    id: "live_comments_pagination",
                    category: "真实接口",
                    title: "评论首屏与第 2 页分页实测",
                    status: .pass,
                    elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                    summary: "走 \(channelLabel) 通道完成首屏（\(page1Count) 条）+ 第 2 页续页（\(page2Count) 条）",
                    metrics: metrics
                )
            } else {
                metrics.append(.init(key: "page2", value: "仅1页"))
                return PerformanceAcceptanceCheckResult(
                    id: "live_comments_pagination",
                    category: "真实接口",
                    title: "评论首屏与第 2 页分页实测",
                    status: .pass,
                    elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                    summary: "走 \(channelLabel) 通道完成评论首屏（\(page1Count) 条，样本无更多分页）",
                    metrics: metrics
                )
            }
        } catch {
            metrics.append(.init(key: "error", value: error.localizedDescription))
            return PerformanceAcceptanceCheckResult(
                id: "live_comments_pagination",
                category: "真实接口",
                title: "评论首屏与第 2 页分页实测",
                status: .fail,
                elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                summary: "\(channelLabel) 评论拉取失败：\(error.localizedDescription)",
                metrics: metrics
            )
        }
    }

    static func runScrollFPSCheck(
        scrollBenchmark: PerformanceAcceptanceScrollBenchmarkController
    ) async -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        guard let sample = await scrollBenchmark.run(durationSeconds: 2.0) else {
            return PerformanceAcceptanceCheckResult(
                id: "scroll_frame_rate",
                category: "真机帧率",
                title: "2 秒高速滚动帧率采样",
                status: .skipped,
                elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                summary: "滚动采样容器未挂载，已跳过",
                metrics: []
            )
        }

        let isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let status: PerformanceAcceptanceCheckStatus
        if sample.hitchCount == 0 && (sample.maxScreenFPS < 120 || isLowPower || sample.p95FrameMilliseconds <= 12.5) {
            status = .pass
        } else if sample.hitchCount == 0 && sample.p95FrameMilliseconds <= 20.0 {
            status = .warn
        } else if sample.hitchCount <= 3 {
            status = .warn
        } else {
            status = .fail
        }

        return PerformanceAcceptanceCheckResult(
            id: "scroll_frame_rate",
            category: "真机帧率",
            title: "2 秒高刷滚动帧率采样",
            status: status,
            elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
            summary: String(
                format: "平均 %.1f FPS · p95 %.1fms · 掉帧 %d 次（屏幕上限 %dHz）",
                sample.averageFPS,
                sample.p95FrameMilliseconds,
                sample.hitchCount,
                sample.maxScreenFPS
            ),
            metrics: [
                .init(key: "avgFPS", value: String(format: "%.1f", sample.averageFPS)),
                .init(key: "avgFrame", value: String(format: "%.1fms", sample.averageFrameMilliseconds)),
                .init(key: "p95Frame", value: String(format: "%.1fms", sample.p95FrameMilliseconds)),
                .init(key: "maxFrame", value: String(format: "%.1fms", sample.maxFrameMilliseconds)),
                .init(key: "hitches", value: "\(sample.hitchCount)"),
                .init(key: "frames", value: "\(sample.frameCount)"),
                .init(key: "screenMaxHz", value: "\(sample.maxScreenFPS)"),
                .init(key: "requestedHz", value: "\(sample.maxScreenFPS)"),
            ]
        )
    }

    static func runCDNThumbnailSavingsCheck(
        sampleCoverURLString: String?
    ) async -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        let syntheticCover = "https://i0.hdslb.com/bfs/archive/selftest-cover.jpg"
        let probeSource = sampleCoverURLString?.normalizedBiliURL()
        let alignmentTarget = (probeSource?.isEmpty == false ? probeSource! : syntheticCover)
        let expectedPrefetchURL = alignmentTarget.biliCoverThumbnailURL(width: 480, height: 270)
        let resolved = DynamicWaterfallCoverThumbnailSizing.resolveCoverRequest(
            rawURLString: alignmentTarget,
            isDrawPhoto: false,
            cardWidth: 180,
            mediaHeight: 101,
            aspectRatio: 16.0 / 9.0
        )
        let bucketAligned = resolved?.targetPixelSize == 480
            && resolved?.url.absoluteString == expectedPrefetchURL
            && (!alignmentTarget.contains("hdslb.com") || resolved?.url.absoluteString.hasSuffix(".webp") == true)
            && (!alignmentTarget.contains("hdslb.com") || resolved?.fallbackURL?.absoluteString == alignmentTarget)

        var metrics: [PerformanceAcceptanceMetric] = [
            .init(key: "waterfallBucket", value: "\(resolved?.targetPixelSize ?? 0)"),
            .init(key: "prefetchAligned", value: bucketAligned ? "true" : "false"),
        ]

        guard bucketAligned else {
            return PerformanceAcceptanceCheckResult(
                id: "cdn_thumbnail_savings",
                category: "图片提速",
                title: "CDN .webp 缩略图降流量与预取对齐",
                status: .fail,
                elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                summary: "瀑布流缩略图分档或 .webp 预取缓存键未对齐",
                metrics: metrics
            )
        }

        guard let liveCover = probeSource,
              liveCover.contains("hdslb.com"),
              let thumbURL = resolved?.url,
              let rawURL = resolved?.fallbackURL ?? URL(string: liveCover),
              thumbURL != rawURL
        else {
            metrics.append(.init(key: "liveSample", value: "offline"))
            return PerformanceAcceptanceCheckResult(
                id: "cdn_thumbnail_savings",
                category: "图片提速",
                title: "CDN .webp 缩略图降流量与预取对齐",
                status: .pass,
                elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                summary: "瀑布流 480×270 .webp 分档与预取缓存键已对齐（无在线样本跳过流量对比）",
                metrics: metrics
            )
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
            let savedPercent = rawResult.bytes > 0
                ? (1.0 - Double(thumbResult.bytes) / Double(rawResult.bytes)) * 100.0
                : 0
            let thumbKB = Double(thumbResult.bytes) / 1024.0
            let rawKB = Double(rawResult.bytes) / 1024.0
            metrics.append(.init(key: "thumbSize", value: String(format: "%.1fKB", thumbKB)))
            metrics.append(.init(key: "rawSize", value: String(format: "%.1fKB", rawKB)))
            metrics.append(.init(key: "saved", value: String(format: "%.1f%%", savedPercent)))
            metrics.append(.init(key: "thumbRTT", value: PerformanceAcceptanceReport.formatMs(thumbResult.elapsedMs)))
            metrics.append(.init(key: "rawRTT", value: PerformanceAcceptanceReport.formatMs(rawResult.elapsedMs)))

            let savedTraffic = thumbResult.bytes > 0 && thumbResult.bytes < rawResult.bytes
            return PerformanceAcceptanceCheckResult(
                id: "cdn_thumbnail_savings",
                category: "图片提速",
                title: "CDN .webp 缩略图降流量与预取对齐",
                status: savedTraffic ? .pass : .warn,
                elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                summary: savedTraffic
                    ? String(
                        format: "480×270 .webp 实测 %.1fKB vs 原图 %.1fKB（省流 %.1f%%），瀑布流预取键已对齐",
                        thumbKB,
                        rawKB,
                        savedPercent
                    )
                    : String(
                        format: "缩略图与预取键已对齐，但本样本压缩幅度偏小（%.1fKB vs %.1fKB）",
                        thumbKB,
                        rawKB
                    ),
                metrics: metrics
            )
        } catch {
            metrics.append(.init(key: "liveError", value: error.localizedDescription))
            return PerformanceAcceptanceCheckResult(
                id: "cdn_thumbnail_savings",
                category: "图片提速",
                title: "CDN .webp 缩略图降流量与预取对齐",
                status: .warn,
                elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                summary: "缩略图分档与预取键已对齐，实网对比采样异常：\(error.localizedDescription)",
                metrics: metrics
            )
        }
    }

    static func runLoadingAccelerationCheck(
        api: BiliAPIClient,
        libraryStore: LibraryStore,
        exercisesLiveHandoff: Bool = true
    ) async -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        let feedSource = libraryStore.homeRecommendFeedSourcePreference
        let guestMode = libraryStore.guestModeEnabled
        let defersNav = !AppDependencies.needsImmediateWBIWarmup(for: feedSource)
        let earlyPrefetchEligible = AppDependencies.shouldRunEarlyHomeRecommendPrefetch(
            feedSource: feedSource,
            guestModeEnabled: guestMode,
            arguments: ["bili"],
            environment: [:]
        )

        let isConservativeEnv = PlaybackEnvironment.current.shouldPreferConservativePlayback
        let activeCommentDelayMs = VideoDetailViewModel.postFirstFrameCommentDelayNanoseconds(
            shouldPreferConservativePlayback: isConservativeEnv
        ) / 1_000_000
        let activeRelatedDelayMs = VideoDetailViewModel.postFirstFrameRelatedDelayNanoseconds(
            shouldPreferConservativePlayback: isConservativeEnv
        ) / 1_000_000
        let normalDelayMs = VideoDetailViewModel.postFirstFrameCommentDelayNanoseconds(
            shouldPreferConservativePlayback: false
        ) / 1_000_000
        let throttledDelayMs = VideoDetailViewModel.postFirstFrameCommentDelayNanoseconds(
            shouldPreferConservativePlayback: true
        ) / 1_000_000
        let normalRelatedDelayMs = VideoDetailViewModel.postFirstFrameRelatedDelayNanoseconds(
            shouldPreferConservativePlayback: false
        ) / 1_000_000
        let throttledRelatedDelayMs = VideoDetailViewModel.postFirstFrameRelatedDelayNanoseconds(
            shouldPreferConservativePlayback: true
        ) / 1_000_000
        let policyValid = normalDelayMs == 0
            && throttledDelayMs == 240
            && normalRelatedDelayMs == 0
            && throttledRelatedDelayMs == 700

        var metrics: [PerformanceAcceptanceMetric] = [
            .init(key: "feedSource", value: feedSource.rawValue),
            .init(key: "deferNav", value: defersNav ? "true" : "false"),
            .init(key: "earlyPrefetch", value: earlyPrefetchEligible ? "true" : "false"),
            .init(key: "conservativeEnv", value: isConservativeEnv ? "true" : "false"),
            .init(key: "commentPostFFDelay", value: "\(activeCommentDelayMs)ms"),
            .init(key: "relatedPostFFDelay", value: "\(activeRelatedDelayMs)ms"),
            .init(key: "commentPolicy", value: "\(normalDelayMs)ms/\(throttledDelayMs)ms"),
            .init(key: "relatedPolicy", value: "\(normalRelatedDelayMs)ms/\(throttledRelatedDelayMs)ms"),
        ]

        guard policyValid else {
            return PerformanceAcceptanceCheckResult(
                id: "loading_acceleration_policies",
                category: "加载调度",
                title: "冷启推荐预热交接与评论 0ms 策略",
                status: .fail,
                elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                summary: "首帧后评论/相关推荐延迟策略异常（comment=\(normalDelayMs)/\(throttledDelayMs)ms, related=\(normalRelatedDelayMs)/\(throttledRelatedDelayMs)ms）",
                metrics: metrics
            )
        }

        guard exercisesLiveHandoff, earlyPrefetchEligible else {
            metrics.append(.init(key: "handoff", value: exercisesLiveHandoff ? "guestWebSkipped" : "staticOnly"))
            return PerformanceAcceptanceCheckResult(
                id: "loading_acceleration_policies",
                category: "加载调度",
                title: "冷启推荐预热交接与评论 0ms 策略",
                status: .pass,
                elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                summary: "调度策略正常（源=\(feedSource.rawValue)、延后/nav=\(defersNav ? "开" : "关")、当前首帧评论/相关延迟=\(activeCommentDelayMs)ms/\(activeRelatedDelayMs)ms）",
                metrics: metrics
            )
        }

        let prewarmStart = CACurrentMediaTime()
        await api.prewarmInitialRecommendFeed()
        let prewarmMs = (CACurrentMediaTime() - prewarmStart) * 1_000
        metrics.append(.init(key: "prewarmRTT", value: PerformanceAcceptanceReport.formatMs(prewarmMs)))

        do {
            let handoffStart = CACurrentMediaTime()
            let videos = try await api.fetchRecommendFeed(freshIndex: 0)
            let handoffMs = (CACurrentMediaTime() - handoffStart) * 1_000
            metrics.append(.init(key: "handoffRTT", value: PerformanceAcceptanceReport.formatMs(handoffMs)))
            metrics.append(.init(key: "handoffItems", value: "\(videos.count)"))

            let instantHandoff = !videos.isEmpty && handoffMs < 50.0
            return PerformanceAcceptanceCheckResult(
                id: "loading_acceleration_policies",
                category: "加载调度",
                title: "冷启推荐预热交接与评论 0ms 策略",
                status: instantHandoff ? .pass : .warn,
                elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                summary: instantHandoff
                    ? "预热交接命中仅 \(PerformanceAcceptanceReport.formatMs(handoffMs))（\(videos.count) 条），延后/nav=\(defersNav ? "开" : "关")，当前首帧评论/相关延迟=\(activeCommentDelayMs)ms/\(activeRelatedDelayMs)ms"
                    : "预热交接未瞬时命中（handoff=\(PerformanceAcceptanceReport.formatMs(handoffMs))，\(videos.count) 条），当前首帧评论/相关延迟=\(activeCommentDelayMs)ms/\(activeRelatedDelayMs)ms",
                metrics: metrics
            )
        } catch {
            metrics.append(.init(key: "handoffError", value: error.localizedDescription))
            return PerformanceAcceptanceCheckResult(
                id: "loading_acceleration_policies",
                category: "加载调度",
                title: "冷启推荐预热交接与评论 0ms 策略",
                status: .warn,
                elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                summary: "首帧评论延迟策略正常（\(activeCommentDelayMs)ms），但推荐交接实测失败：\(error.localizedDescription)",
                metrics: metrics
            )
        }
    }

    static func runHomeColdStartSnapshotCheck(
        libraryStore: LibraryStore,
        sessionStore: SessionStore
    ) async -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()
        let guestMode = libraryStore.guestModeEnabled
        let feedSource = libraryStore.homeRecommendFeedSourcePreference
        let identityKey = sessionStore.recommendCacheIdentityKey(guestModeEnabled: guestMode)

        let diskReadStart = CACurrentMediaTime()
        let diskSnapshot = await Task.detached(priority: .userInitiated) {
            HomeFeedSnapshotCache.load(
                mode: .recommend,
                guestModeEnabled: guestMode,
                recommendSource: feedSource,
                accountIdentityKey: identityKey
            )
        }.value
        let diskReadMs = (CACurrentMediaTime() - diskReadStart) * 1_000

        // Exercise cold-start scroll-safe banner staging inside a completely isolated ViewModel.
        let suiteName = "cc.bili.selftest.homeSnapshot.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let isolatedLibrary = LibraryStore(userDefaults: defaults)
        let isolatedAPI = BiliAPIClient(
            session: URLSession(configuration: .ephemeral),
            sessionStore: sessionStore,
            libraryStore: isolatedLibrary,
            homeRecommendDiagnosticsStore: .shared
        )
        let isolatedStorage = HomeFeedSnapshotStorage(
            delay: 0.01,
            read: { _ in nil },
            write: { _, _, _ in },
            removeAll: {}
        )
        let model = HomeViewModel(
            api: isolatedAPI,
            libraryStore: isolatedLibrary,
            sessionStore: sessionStore,
            snapshotStorage: isolatedStorage
        )

        var bannerGuardPassed = false
        if let cachedVideo = try? makeSyntheticVideoItem(aid: 1001, bvid: "BV1ColdCached"),
           let freshVideo = try? makeSyntheticVideoItem(aid: 1002, bvid: "BV1ColdFresh") {
            model.updateFeed([cachedVideo])
            model.isDisplayingColdStartSnapshot = true
            model.setBackgroundColdStartRefreshing(true)
            model.markColdStartScrollInteractionIfNeeded()
            model.stagePendingColdStartFreshVideos([freshVideo])
            let stayedOnCached = model.videos.map(\.bvid) == ["BV1ColdCached"]
                && model.hasUserScrolledDuringColdStartRefresh
                && model.pendingColdStartFreshCount == 1
            model.applyPendingColdStartFreshVideos()
            let appliedFreshWithDivider = model.videos.map(\.bvid) == ["BV1ColdFresh", "BV1ColdCached"]
                && model.lastSeenMarkerIndex == 1
                && model.pendingColdStartFreshCount == 0
            bannerGuardPassed = stayedOnCached && appliedFreshWithDivider
        }

        let diskHit = (diskSnapshot?.videos.isEmpty == false)
        let diskCount = diskSnapshot?.videos.count ?? 0
        let metrics: [PerformanceAcceptanceMetric] = [
            .init(key: "diskSnapshotHit", value: diskHit ? "true" : "false"),
            .init(key: "diskSnapshotCount", value: "\(diskCount)"),
            .init(key: "diskReadMs", value: PerformanceAcceptanceReport.formatMs(diskReadMs)),
            .init(key: "scrollBannerGuard", value: bannerGuardPassed ? "pass" : "fail"),
            .init(key: "feedSource", value: feedSource.rawValue),
        ]

        let summary: String
        if !bannerGuardPassed {
            summary = "首页冷启防跳动胶囊逻辑校验失败"
        } else if diskHit {
            summary = "本地首页快照读取仅 \(PerformanceAcceptanceReport.formatMs(diskReadMs))（\(diskCount) 条），二次冷启可秒开且滑动防跳动策略正常"
        } else {
            summary = "冷启防跳动胶囊逻辑正常；当前账号暂无磁盘快照（返回首页加载一次后二次冷启即秒开）"
        }

        return PerformanceAcceptanceCheckResult(
            id: "home_cold_start_snapshot",
            category: "首页冷启",
            title: "首页冷启快照秒开与防跳动胶囊",
            status: bannerGuardPassed ? .pass : .fail,
            elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
            summary: summary,
            metrics: metrics
        )
    }

    static func runCDNRoutingAndThroughputCheck(
        api: BiliAPIClient,
        libraryStore: LibraryStore,
        exercisesLiveProbe: Bool = true
    ) async -> PerformanceAcceptanceCheckResult {
        let started = CACurrentMediaTime()

        let cosov = URL(string: "https://upos-sz-mirrorcosov.bilivideo.com/upgcxcode/01/v.m4s?os=cosovbv&upsig=cosov")!
        let akamai = URL(string: "https://upos-hz-mirrorakam.akamaized.net/upgcxcode/01/v.m4s?os=akam&hdnts=exp%3D1~hmac%3Dabc")!
        let mcdn = URL(string: "https://xy11x22x33x44xy.mcdn.bilivideo.cn:4483/v1/resource/v.m4s?t=1")!
        let hw = URL(string: "https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/01/v.m4s?os=hw&upsig=hw")!

        let akamaiIntact = PlaybackCDNPreference.akamai.preferredURLs(primary: cosov, backups: [akamai]).primary?.absoluteString == akamai.absoluteString
        let akamaiNoFabrication = PlaybackCDNPreference.akamai.preferredURLs(primary: cosov, backups: []).primary?.absoluteString == cosov.absoluteString
        let autoSkipsMCDN = PlaybackCDNPreference.automatic.preferredURLs(primary: mcdn, backups: [hw]).primary == hw
        let backupSkipsMCDN = PlaybackCDNPreference.backupURL.preferredURLs(primary: mcdn, backups: [cosov]).primary == cosov
        let backupRescuesAllMCDN = PlaybackCDNPreference.backupURL.preferredURLs(primary: mcdn, backups: []).primary?.host == "proxy-tf-all-ws.bilivideo.com"

        let throttled = PlaybackCDNProbeResult(
            preference: .cos,
            elapsedMilliseconds: 25,
            didSucceed: true,
            errorDescription: nil,
            probeMode: .realPlaybackURL,
            measuredBytes: 262_144,
            downloadKilobytesPerSecond: 300
        )
        let fast = PlaybackCDNProbeResult(
            preference: .hw,
            elapsedMilliseconds: 55,
            didSucceed: true,
            errorDescription: nil,
            probeMode: .realPlaybackURL,
            measuredBytes: 262_144,
            downloadKilobytesPerSecond: 10_240
        )
        let throughputOrderValid = PlaybackCDNProbeService.sortedResults([throttled, fast]).first?.preference == .hw
        let routingContractValid = akamaiIntact
            && akamaiNoFabrication
            && autoSkipsMCDN
            && backupSkipsMCDN
            && backupRescuesAllMCDN
            && throughputOrderValid

        let activePref = libraryStore.playbackCDNPreference
        let effectivePref = libraryStore.effectivePlaybackCDNPreference
        let existingSnapshot = libraryStore.playbackCDNProbeSnapshotForCurrentContext
        let existingRecommended = existingSnapshot?.recommendedPreference.flatMap { existingSnapshot?.result(for: $0) }

        var metrics: [PerformanceAcceptanceMetric] = [
            .init(key: "akamaiIntact", value: (akamaiIntact && akamaiNoFabrication) ? "true" : "false"),
            .init(key: "pcdnAvoided", value: (autoSkipsMCDN && backupSkipsMCDN && backupRescuesAllMCDN) ? "true" : "false"),
            .init(key: "throughputSort", value: throughputOrderValid ? "true" : "false"),
            .init(key: "cdnPref", value: activePref.rawValue),
            .init(key: "effectiveCDN", value: effectivePref.rawValue),
            .init(key: "audioIndependent", value: libraryStore.prefersBackupAudioURL ? "true" : "false"),
        ]

        if let existingRecommended {
            metrics.append(.init(key: "cachedProbe", value: "\(existingRecommended.preference.rawValue)(\(existingRecommended.formattedMetricsSummary))"))
        }

        guard routingContractValid else {
            return PerformanceAcceptanceCheckResult(
                id: "cdn_routing_and_throughput",
                category: "CDN 链路",
                title: "CDN 防 PCDN / Akamai 签名与吞吐测速",
                status: .fail,
                elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                summary: "CDN 路由或吞吐排序校验异常",
                metrics: metrics
            )
        }

        guard exercisesLiveProbe else {
            metrics.append(.init(key: "liveProbe", value: "staticOnly"))
            return PerformanceAcceptanceCheckResult(
                id: "cdn_routing_and_throughput",
                category: "CDN 链路",
                title: "CDN 防 PCDN / Akamai 签名与吞吐测速",
                status: .pass,
                elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                summary: "Akamai 签名保留、自动/备用避开 PCDN 与限速节点降权全部通过",
                metrics: metrics
            )
        }

        do {
            let resolved = libraryStore.resolvedPlaybackCDNProbeVideo
            let playData = try await api.fetchPlayURLUncached(bvid: resolved.video.bvid, cid: resolved.video.cid)
            let urls = PlaybackCDNSettingsProbe.playbackURLs(in: playData)
            guard !urls.isEmpty else {
                metrics.append(.init(key: "liveProbe", value: "noURLs"))
                return PerformanceAcceptanceCheckResult(
                    id: "cdn_routing_and_throughput",
                    category: "CDN 链路",
                    title: "CDN 防 PCDN / Akamai 签名与吞吐测速",
                    status: .warn,
                    elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                    summary: "路由策略全部通过，但样本未返回可用播放流",
                    metrics: metrics
                )
            }

            let targetPref = effectivePref.isManualHost ? effectivePref : .hw
            let targetURL = targetPref.preferredURLs(primary: urls.first, backups: Array(urls.dropFirst())).primary ?? urls[0]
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
                request: request,
                policy: .playbackProbe
            )
            let sec = max(CACurrentMediaTime() - t0, 0.005)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let kbps = (Double(data.count) / 1024.0) / sec
            let speedText = kbps >= 1024
                ? String(format: "%.1f MB/s", kbps / 1024.0)
                : "\(Int(kbps.rounded())) KB/s"
            let elapsedMs = Int(sec * 1_000)
            metrics.append(.init(key: "liveNode", value: targetPref.rawValue))
            metrics.append(.init(key: "liveHTTP", value: "\(statusCode)"))
            metrics.append(.init(key: "liveBytes", value: "\(data.count)"))
            metrics.append(.init(key: "liveRTT", value: "\(elapsedMs)ms"))
            metrics.append(.init(key: "liveSpeed", value: speedText))

            let ok = (statusCode == 206 || statusCode == 200) && data.count >= 8 * 1024
            return PerformanceAcceptanceCheckResult(
                id: "cdn_routing_and_throughput",
                category: "CDN 链路",
                title: "CDN 防 PCDN / Akamai 签名与吞吐测速",
                status: ok ? .pass : .warn,
                elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                summary: ok
                    ? "防 PCDN 与 Akamai 签名校验通过；实测 \(targetPref.title) 256KB 耗时 \(elapsedMs)ms（\(speedText)）"
                    : "路由策略通过，但实测节点返回 HTTP \(statusCode)（\(data.count)B）",
                metrics: metrics
            )
        } catch {
            metrics.append(.init(key: "liveError", value: error.localizedDescription))
            return PerformanceAcceptanceCheckResult(
                id: "cdn_routing_and_throughput",
                category: "CDN 链路",
                title: "CDN 防 PCDN / Akamai 签名与吞吐测速",
                status: .warn,
                elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
                summary: "防 PCDN 与 Akamai 签名校验通过，实网单节点吞吐抽测异常：\(error.localizedDescription)",
                metrics: metrics
            )
        }
    }

    static func runVideoCodecDefaultAndAV1GateCheck(
        libraryStore: LibraryStore
    ) -> PerformanceAcceptanceCheckResult {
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
        let policyValid = av1SupportedOrder == [.av1, .hevc, .h264]
            && av1UnsupportedOrder == [.hevc, .h264]
            && strippedStoredOrder == [.hevc, .h264]
            && (deviceSupportsAV1 || !activeOrder.contains(.av1))

        let activeOrderText = activeOrder.map(\.title).joined(separator: "→")
        let defaultOrderText = VideoCodecPreference.defaultValue.codecOrder.map(\.title).joined(separator: "→")

        return PerformanceAcceptanceCheckResult(
            id: "codec_default_and_av1_gate",
            category: "解码策略",
            title: "默认解码顺序与 AV1 硬解门控",
            status: policyValid ? .pass : .fail,
            elapsedMilliseconds: (CACurrentMediaTime() - started) * 1_000,
            summary: policyValid
                ? "设备 AV1 硬解=\(deviceSupportsAV1 ? "支持" : "不支持")，默认顺序=\(defaultOrderText)，当前生效=\(activeOrderText)"
                : "默认解码顺序或不支持 AV1 设备关闭门控校验异常",
            metrics: [
                .init(key: "deviceAV1", value: deviceSupportsAV1 ? "true" : "false"),
                .init(key: "defaultOrder", value: defaultOrderText),
                .init(key: "activeOrder", value: activeOrderText),
                .init(key: "unsupportedFallback", value: av1UnsupportedOrder.map(\.title).joined(separator: "→")),
            ]
        )
    }

    // MARK: - Helpers

    private static func makeSyntheticVideoItem(aid: Int, bvid: String) throws -> VideoItem {
        let json = """
        {
          "aid": \(aid),
          "bvid": "\(bvid)",
          "cid": \(aid * 10),
          "title": "SelfTestVideo",
          "pic": "https://i0.hdslb.com/bfs/archive/\(bvid).jpg",
          "duration": 120,
          "owner": {"mid": 1001, "name": "SelfTestUP"},
          "stat": {"view": 1000, "danmaku": 10, "like": 50}
        }
        """
        return try JSONDecoder.bili.decode(VideoItem.self, from: Data(json.utf8))
    }

    private static func formatStartupBaselineLines() -> [String] {
        let snapshots = Array(StageOneBaselineMetricsStore.shared.history.snapshots.suffix(8).reversed())
        return snapshots.map { snap in
            let time = PlayerDiagnosticsTimestampFormatter.iso8601UTCString(for: snap.launchStartedAt)
            let interactive = snap.homeFirstInteractiveMilliseconds.map { "\($0)ms" } ?? "-"
            let homeData = snap.homeFirstDataMilliseconds.map { "\($0)ms" } ?? "-"
            let dynData = snap.dynamicFirstDataMilliseconds.map { "\($0)ms" } ?? "-"
            let warmupStart = snap.startupWarmupStartedMilliseconds.map { "\($0)ms" } ?? "-"
            let warmupEnd = snap.startupWarmupFinishedMilliseconds.map { "\($0)ms" } ?? "-"
            return "\(time) | 首交互=\(interactive) · 首页首数=\(homeData) · 动态首数=\(dynData) · 预热=\(warmupStart)->\(warmupEnd) · 网络合流=\(snap.networkRefreshBatchCount)/\(snap.networkRawChangeCount)"
        }
    }

    private static func makeSyntheticDynamicItem(
        id: String,
        text: String,
        width: Int?,
        height: Int?
    ) throws -> DynamicFeedItem {
        let drawJSON: String
        if let width, let height {
            drawJSON = """
            "major":{"type":"MAJOR_TYPE_DRAW","draw":{"id":1,"items":[{"src":"https://i0.hdslb.com/bfs/new_dyn/\(id).jpg","width":\(width),"height":\(height)}]}}
            """
        } else {
            drawJSON = "\"major\":null"
        }
        let json = """
        {
          "id_str": "\(id)",
          "type": "DYNAMIC_TYPE_DRAW",
          "modules": {
            "module_author": {"mid": 1001, "name": "BenchmarkUP", "face": "https://i0.hdslb.com/bfs/face/bench.jpg", "pub_time": "1分钟前"},
            "module_dynamic": {
              "desc": {"text": "\(text)", "rich_text_nodes": [{"type": "RICH_TEXT_NODE_TYPE_TEXT", "text": "\(text)"}]},
              \(drawJSON)
            }
          }
        }
        """
        return try JSONDecoder.bili.decode(DynamicFeedItem.self, from: Data(json.utf8))
    }

    private static func hardwareModelIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let bytes = withUnsafeBytes(of: &systemInfo.machine) { rawBuffer in
            rawBuffer.prefix { $0 != 0 }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func networkLabel(_ networkClass: PlaybackEnvironment.NetworkClass) -> String {
        switch networkClass {
        case .wifi: return "Wi-Fi"
        case .cellular: return "蜂窝"
        case .constrained: return "受限网络"
        case .unknown: return "未知"
        }
    }

    private static func thermalLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }
}

private nonisolated final class AcceptanceWriteTrackingUserDefaults: UserDefaults, @unchecked Sendable {
    private let lock = NSLock()
    private var storedWriteCount = 0
    private var storedRemoveCount = 0

    var writeCount: Int {
        lock.withLock { storedWriteCount }
    }

    var removeCount: Int {
        lock.withLock { storedRemoveCount }
    }

    func resetCounters() {
        lock.withLock {
            storedWriteCount = 0
            storedRemoveCount = 0
        }
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        lock.withLock { storedWriteCount += 1 }
        super.set(value, forKey: defaultName)
    }

    override func set(_ value: Bool, forKey defaultName: String) {
        lock.withLock { storedWriteCount += 1 }
        super.set(value, forKey: defaultName)
    }

    override func set(_ value: Int, forKey defaultName: String) {
        lock.withLock { storedWriteCount += 1 }
        super.set(value, forKey: defaultName)
    }

    override func set(_ value: Double, forKey defaultName: String) {
        lock.withLock { storedWriteCount += 1 }
        super.set(value, forKey: defaultName)
    }

    override func removeObject(forKey defaultName: String) {
        lock.withLock { storedRemoveCount += 1 }
        super.removeObject(forKey: defaultName)
    }
}
