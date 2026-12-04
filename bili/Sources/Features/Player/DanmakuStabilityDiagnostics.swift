import Combine
import Darwin
import Foundation
import QuartzCore
import SwiftUI
import UIKit

nonisolated enum DanmakuStabilityInspectMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case realVideo60s
    case realVideo180s
    case continuousManual
    case syntheticStress60s

    var id: String { rawValue }
    var title: String {
        switch self {
        case .realVideo60s: "真实视频巡检（60秒）"
        case .realVideo180s: "长时稳定性巡检（3分钟）"
        case .continuousManual: "持续自由巡检（手动结束）"
        case .syntheticStress60s: "高密弹幕墙基准压测（60秒）"
        }
    }
    var shortTitle: String {
        switch self {
        case .realVideo60s: "60秒巡检"
        case .realVideo180s: "3分钟巡检"
        case .continuousManual: "自由巡检"
        case .syntheticStress60s: "高密压测"
        }
    }
    var plannedDurationSeconds: TimeInterval? {
        switch self {
        case .realVideo60s, .syntheticStress60s: 60
        case .realVideo180s: 180
        case .continuousManual: nil
        }
    }
}

nonisolated enum DanmakuStabilityVerdict: String, Codable, Sendable {
    case pass
    case warn
    case fail

    var title: String {
        switch self {
        case .pass: "稳定 PASS"
        case .warn: "轻度波动 WARN"
        case .fail: "存在掉帧 FAIL"
        }
    }
    var badgeLabel: String {
        switch self {
        case .pass: "PASS"
        case .warn: "WARN"
        case .fail: "FAIL"
        }
    }
}

nonisolated struct DanmakuStabilityWindowSample: Codable, Equatable, Sendable, Identifiable {
    let index: Int
    let startOffsetSeconds: Double
    let endOffsetSeconds: Double
    let fps: Double
    let p95FrameMilliseconds: Double
    let maxFrameMilliseconds: Double
    let microHitchCount: Int
    let severeHitchCount: Int
    let peakActiveBullets: Int
    let placedDelta: Int
    let syncRasterDelta: Int
    let prewarmDelta: Int
    let deferredBusyPeak: Int
    let availableMemoryMB: Int
    let thermalState: String
    var maxDanmakuWorkMilliseconds: Double? = nil
    var id: Int { index }
}

nonisolated struct DanmakuStabilityReport: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let startedAt: Date
    let finishedAt: Date
    let elapsedSeconds: Double
    let mode: DanmakuStabilityInspectMode
    let status: String
    let verdict: DanmakuStabilityVerdict
    let verdictSummary: String
    let appVersion: String
    let buildNumber: String
    let deviceModel: String
    let systemVersion: String
    let videoID: String
    let videoQuality: String
    let playbackRate: Double
    var presentationMode: String? = nil
    let targetFPS: Int
    let totalFrames: Int
    let averageFPS: Double
    let minimumWindowFPS: Double
    let averageFrameMilliseconds: Double
    let p95FrameMilliseconds: Double
    let p99FrameMilliseconds: Double
    let maxFrameMilliseconds: Double
    let microHitchCount: Int
    let severeHitchCount: Int
    let hangCount: Int
    let hitchTimeRatioPromille: Double
    var maxDanmakuWorkMilliseconds: Double? = nil
    var danmakuSevereHitchCount: Int? = nil
    var externalSevereHitchCount: Int? = nil
    var majorHitchCount: Int? = nil
    let peakActiveBullets: Int
    let averageActiveBullets: Double
    let peakPooledLayers: Int
    let peakDeferredBusyCount: Int
    let placedBulletsDelta: Int
    let syncRasterizationDelta: Int
    let backgroundPrewarmDelta: Int
    let cacheHitRatePercent: Double
    let resyncCountDelta: Int
    let minAvailableMemoryMB: Int
    let peakThermalState: String
    let windows: [DanmakuStabilityWindowSample]

    var exportText: String {
        var lines = [
            "=== 弹幕稳定性巡检报告 ===",
            "结论: \(verdict.title) (\(verdictSummary))",
            "模式: \(mode.title) · 状态: \(status == "completed" ? "完整结束" : "提前结束") · 时长: \(String(format: "%.1fs", elapsedSeconds))",
            "设备: \(deviceModel) iOS \(systemVersion) · App \(appVersion) (\(buildNumber))",
            "视频: \(videoID) · 清晰度: \(videoQuality) · 倍速: \(String(format: "%.2gx", playbackRate)) · 形态: \(presentationMode ?? "-")",
            "帧率: 平均 \(String(format: "%.1f", averageFPS)) fps · 最低窗口 \(String(format: "%.1f", minimumWindowFPS)) fps · 目标 \(targetFPS) Hz · 总帧数 \(totalFrames)",
            "帧耗时: avg \(String(format: "%.2f", averageFrameMilliseconds))ms · P95 \(String(format: "%.2f", p95FrameMilliseconds))ms · P99 \(String(format: "%.2f", p99FrameMilliseconds))ms · max \(String(format: "%.2f", maxFrameMilliseconds))ms",
            "掉帧统计: 卡顿占比 \(String(format: "%.2f", hitchTimeRatioPromille))‰ · 微掉帧 \(microHitchCount) · 明显卡顿(>34ms) \(severeHitchCount) · 严重停顿(>250ms) \(hangCount)",
            "卡顿归因: 弹幕主线程峰值 \(String(format: "%.2f", maxDanmakuWorkMilliseconds ?? 0))ms · 弹幕关联卡顿 \(danmakuSevereHitchCount ?? 0) · 外部/系统卡顿 \(externalSevereHitchCount ?? 0)",
            "弹幕引擎: 同屏峰值 \(peakActiveBullets) · 同屏均值 \(String(format: "%.1f", averageActiveBullets)) · 累计上屏 \(placedBulletsDelta) · 轨道限流峰值 \(peakDeferredBusyCount) · 重同步 \(resyncCountDelta)",
            "光栅化与缓存: 命中率 \(String(format: "%.1f", cacheHitRatePercent))% · 后台预热 \(backgroundPrewarmDelta) · 主线程同步兜底 \(syncRasterizationDelta) · 图层池峰值 \(peakPooledLayers)",
            "系统状态: 最低可用内存 \(minAvailableMemoryMB) MB · 最高温控 \(peakThermalState)",
        ]
        if !windows.isEmpty {
            lines.append("--- 5秒分段明细 ---")
            for w in windows {
                let dmMaxText = String(format: "%.1f", w.maxDanmakuWorkMilliseconds ?? 0)
                lines.append(
                    String(
                        format: "#%02d [%.0f-%.0fs] fps=%.1f p95=%.1fms max=%.1fms micro=%d severe=%d peak=%d placed=%d sync=%d prewarm=%d dmMax=%@ms mem=%dMB %@",
                        w.index, w.startOffsetSeconds, w.endOffsetSeconds, w.fps, w.p95FrameMilliseconds,
                        w.maxFrameMilliseconds, w.microHitchCount, w.severeHitchCount, w.peakActiveBullets,
                        w.placedDelta, w.syncRasterDelta, w.prewarmDelta, dmMaxText, w.availableMemoryMB, w.thermalState))
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(self), let json = String(data: data, encoding: .utf8) {
            lines.append("--- JSON ---")
            lines.append(json)
        }
        return lines.joined(separator: "\n")
    }
}

@MainActor final class DanmakuStabilityStressStore: ObservableObject {
    static let shared = DanmakuStabilityStressStore()
    struct OverlayPayload: Equatable {
        let items: [DanmakuItem]
        let revision: Int
        let settings: DanmakuSettings
        static func == (lhs: OverlayPayload, rhs: OverlayPayload) -> Bool {
            lhs.revision == rhs.revision && lhs.settings == rhs.settings
        }
    }
    @Published private(set) var activeOverlay: OverlayPayload?
    private var revisionCounter = 0
    private init() {}

    func activate(around currentTime: TimeInterval, baseSettings: DanmakuSettings) {
        revisionCounter &+= 1
        let items = Self.generateDeterministicStressItems(
            startTime: max(0, currentTime), duration: 75, generation: revisionCounter)
        var stressKit = baseSettings.danmakuKit.normalized
        stressKit.displayArea = .full
        stressKit.allowsDanmakuOverlap = true
        stressKit.maxVisibleCount = DanmakuKitRenderSettings.unlimitedVisibleCountValue
        let stressSettings = DanmakuSettings(
            loadFactor: 1.0, hidesInPortrait: false, danmakuKit: stressKit).normalized
        activeOverlay = OverlayPayload(items: items, revision: revisionCounter, settings: stressSettings)
    }

    func clear() {
        guard activeOverlay != nil else { return }
        activeOverlay = nil
    }

    nonisolated static func generateDeterministicStressItems(
        startTime: TimeInterval, duration: TimeInterval = 75, generation: Int = 1
    ) -> [DanmakuItem] {
        let phrases = [
            "前方高能弹幕护体！", "哈哈哈哈哈这也太真实了", "因为今天哈萨克斯坦是周末", "2333333333",
            "这波操作直接拉满细节到位", "名场面打卡留念", "好帅啊这一段运镜绝了",
            "不要随便让人看你的粉丝数，小心有绑架的", "确实要听当地人的，不然很危险",
            "做的很好，下次不要再做了（狗头）", "太牛了我说，直接起飞", "AWSL", "泪目了家人们",
            "这段剪辑配合背景音乐简直满分", "细节狂魔实锤了", "来了来了终于更新了",
            "前方核能注意保护耳朵", "这个转场丝滑到离谱", "先赞后看养成好习惯",
            "经典永流传，二刷打卡", "满屏弹幕测试 120Hz 稳定性", "关键单车还不行哈哈哈",
            "这画质配高密弹幕丝毫不卡", "完结撒花感谢制作组"
        ]
        let colorfulPalette: [UInt32] = [0xFFAA02, 0x66CCFF, 0xFE0302, 0x00CD00, 0xF9A8D4]
        let clampedStart = max(0, startTime)
        let step: TimeInterval = 0.045
        let count = max(1, Int((max(duration, 1) / step).rounded(.up)))
        var items = [DanmakuItem]()
        items.reserveCapacity(count)
        for index in 0..<count {
            let timestamp = clampedStart + Double(index) * step
            let phrase = phrases[index % phrases.count]
            let bucket = index % 100
            let mode: Int
            let color: UInt32
            let colorful: Int
            if bucket < 72 {
                mode = 1
                color = 0xFFFFFF
                colorful = 0
            } else if bucket < 86 {
                mode = 1
                color = colorfulPalette[index % colorfulPalette.count]
                colorful = 0
            } else if bucket < 94 {
                mode = 1
                color = 0xFFFFFF
                colorful = DanmakuItem.vipGradualColorType
            } else if bucket < 97 {
                mode = 5
                color = 0xFFFFFF
                colorful = 0
            } else {
                mode = 4
                color = 0x66CCFF
                colorful = 0
            }
            items.append(DanmakuItem(
                id: "stress-\(generation)-\(index)", time: timestamp, mode: mode, fontSize: 25,
                color: color, colorful: colorful, text: phrase))
        }
        return items
    }
}

@MainActor final class DanmakuStabilityReportStore: ObservableObject {
    static let shared = DanmakuStabilityReportStore()
    @Published private(set) var latestReport: DanmakuStabilityReport?
    @Published private(set) var persistenceError: String?
    private let fileURL: URL

    private init() {
        let baseDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = baseDir.appendingPathComponent("DanmakuStabilityReport", isDirectory: true)
        fileURL = dir.appendingPathComponent("latest.json")
        load()
    }

    func save(_ report: DanmakuStabilityReport) {
        latestReport = report
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(report)
            try data.write(to: fileURL, options: .atomic)
            persistenceError = nil
        } catch {
            persistenceError = "保存巡检报告失败：\(error.localizedDescription)"
        }
    }

    func clear() {
        latestReport = nil
        try? FileManager.default.removeItem(at: fileURL)
        persistenceError = nil
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            latestReport = try decoder.decode(DanmakuStabilityReport.self, from: data)
            persistenceError = nil
        } catch {
            persistenceError = "读取历史巡检报告失败：\(error.localizedDescription)"
        }
    }
}

@MainActor final class DanmakuStabilityInspector: NSObject, ObservableObject {
    static let shared = DanmakuStabilityInspector()
    @Published private(set) var isRunning = false
    @Published private(set) var activeMode: DanmakuStabilityInspectMode?
    @Published private(set) var liveElapsedSeconds = 0
    @Published private(set) var liveRemainingSeconds: Int?
    @Published private(set) var liveFPS: Double = 0
    @Published private(set) var liveActiveBullets = 0
    @Published private(set) var liveCacheHitPercent = 100
    @Published private(set) var liveSevereHitches = 0
    @Published private(set) var recentCompletionBannerReport: DanmakuStabilityReport?

    private(set) static var isSamplingActive = false
    private static var pendingDanmakuWorkSeconds: Double = 0
    static func beginMainThreadWorkSample() -> CFTimeInterval {
        isSamplingActive ? CACurrentMediaTime() : 0
    }
    static func endMainThreadWorkSample(_ start: CFTimeInterval) {
        guard start > 0, isSamplingActive else { return }
        pendingDanmakuWorkSeconds += max(0, CACurrentMediaTime() - start)
    }

    private weak var activeRenderer: DanmakuSynchronizedLayerView?
    private weak var trackedPlayerViewModel: PlayerStateViewModel?
    private var displayLink: CADisplayLink?
    private var backgroundObserver: NSObjectProtocol?
    private var bannerClearTask: Task<Void, Never>?
    private var warmupDelaySeconds: TimeInterval = 0
    private var warmupOriginTimestamp: CFTimeInterval?
    private var originalIdleTimerDisabled: Bool?

    private var currentVideoID = "-"
    private var currentQuality = "-"
    private var currentPlaybackRate = 1.0
    private var currentPresentationMode = "-"
    private var runStartDate = Date()
    private var runStartTimestamp: CFTimeInterval?
    private var lastFrameTimestamp: CFTimeInterval?
    private var expectedNextFrameTimestamp: CFTimeInterval?
    private var previousExpectedDuration: CFTimeInterval = 1.0 / 60.0
    private var maxHitchLatenessSeconds: Double = 0
    private var windowMaxLatenessSeconds: Double = 0
    private var lastSecondSampleTimestamp: CFTimeInterval = 0
    private var windowStartTimestamp: CFTimeInterval = 0
    private var windowIndex = 0
    private var targetFrameDuration: CFTimeInterval = 1.0 / 60.0

    private var allIntervals: [Double] = []
    private var windowIntervals: [Double] = []
    private var windows: [DanmakuStabilityWindowSample] = []

    private var microHitchCount = 0
    private var severeHitchCount = 0
    private var danmakuSevereHitchCount = 0
    private var externalSevereHitchCount = 0
    private var majorHitchCount = 0
    private var hangCount = 0
    private var maxDanmakuWorkMilliseconds: Double = 0
    private var windowMaxDanmakuWorkMilliseconds: Double = 0
    private var hitchExcessSeconds: Double = 0
    private var windowMicroHitchCount = 0
    private var windowSevereHitchCount = 0

    private var baselineTelemetry = DanmakuRendererTelemetrySnapshot()
    private var windowBaselineTelemetry = DanmakuRendererTelemetrySnapshot()
    private var lastSampledTelemetry = DanmakuRendererTelemetrySnapshot()
    private var peakActiveBullets = 0
    private var activeBulletsSampleSum = 0
    private var activeBulletsSampleCount = 0
    private var peakPooledLayers = 0
    private var peakDeferredBusyCount = 0
    private var windowPeakActiveBullets = 0
    private var windowDeferredBusyPeak = 0
    private var minAvailableMemoryMB = Int.max
    private var peakThermalRank = 0
    private var windowMinMemoryMB = Int.max
    private var windowPeakThermalRank = 0

    private override init() { super.init() }

    func registerRenderer(_ renderer: DanmakuSynchronizedLayerView) {
        activeRenderer = renderer
    }

    func unregisterRenderer(_ renderer: DanmakuSynchronizedLayerView) {
        if activeRenderer === renderer { activeRenderer = nil }
    }

    func currentTelemetrySnapshot() -> DanmakuRendererTelemetrySnapshot {
        activeRenderer?.telemetrySnapshot ?? lastSampledTelemetry
    }

    func dismissCompletionBanner() {
        bannerClearTask?.cancel()
        bannerClearTask = nil
        recentCompletionBannerReport = nil
    }

    func start(
        mode: DanmakuStabilityInspectMode,
        detailViewModel: VideoDetailViewModel? = nil,
        playerViewModel: PlayerStateViewModel? = nil,
        installDisplayLink: Bool = true,
        warmupDelaySeconds: TimeInterval = 0
    ) {
        if isRunning { stop(completedNormally: false) }
        dismissCompletionBanner()

        if let detailViewModel, !detailViewModel.isDanmakuEnabled {
            detailViewModel.toggleDanmaku()
        }
        if let playerViewModel, !playerViewModel.isPlaying {
            playerViewModel.playFromUserInteraction()
        }
        if mode == .syntheticStress60s {
            DanmakuStabilityStressStore.shared.activate(
                around: playerViewModel?.playbackClock.currentTime ?? 0,
                baseSettings: detailViewModel?.danmakuSettings ?? .default)
        } else {
            DanmakuStabilityStressStore.shared.clear()
        }

        trackedPlayerViewModel = playerViewModel
        currentVideoID = detailViewModel?.detail.bvid.trimmedNil ?? "standalone"
        currentQuality = detailViewModel?.playbackRenderStore.qualityControlStore.qualityAccessoryButtonTitle ?? "-"
        currentPlaybackRate = playerViewModel?.playbackRate.rawValue ?? 1.0
        currentPresentationMode = resolvedPresentationMode()

        Self.pendingDanmakuWorkSeconds = 0
        Self.isSamplingActive = true
        activeMode = mode
        isRunning = true
        runStartDate = Date()
        let maxFPS = activeScreen()?.maximumFramesPerSecond ?? 60
        self.warmupDelaySeconds = max(0, warmupDelaySeconds)
        self.warmupOriginTimestamp = nil
        runStartTimestamp = nil
        lastFrameTimestamp = nil
        expectedNextFrameTimestamp = nil
        previousExpectedDuration = 1.0 / Double(max(maxFPS, 60))
        maxHitchLatenessSeconds = 0
        windowMaxLatenessSeconds = 0
        lastSecondSampleTimestamp = 0
        windowStartTimestamp = 0
        windowIndex = 0
        targetFrameDuration = 1.0 / Double(max(maxFPS, 60))

        allIntervals.removeAll(keepingCapacity: true)
        allIntervals.reserveCapacity(15_000)
        windowIntervals.removeAll(keepingCapacity: true)
        windowIntervals.reserveCapacity(700)
        windows.removeAll(keepingCapacity: true)

        microHitchCount = 0
        severeHitchCount = 0
        danmakuSevereHitchCount = 0
        externalSevereHitchCount = 0
        majorHitchCount = 0
        hangCount = 0
        maxDanmakuWorkMilliseconds = 0
        windowMaxDanmakuWorkMilliseconds = 0
        hitchExcessSeconds = 0
        windowMicroHitchCount = 0
        windowSevereHitchCount = 0

        let initialTelemetry = activeRenderer?.telemetrySnapshot ?? DanmakuRendererTelemetrySnapshot()
        baselineTelemetry = initialTelemetry
        windowBaselineTelemetry = initialTelemetry
        lastSampledTelemetry = initialTelemetry
        peakActiveBullets = initialTelemetry.activeCount
        activeBulletsSampleSum = 0
        activeBulletsSampleCount = 0
        peakPooledLayers = initialTelemetry.pooledCount
        peakDeferredBusyCount = initialTelemetry.deferredBusyCount
        windowPeakActiveBullets = initialTelemetry.activeCount
        windowDeferredBusyPeak = initialTelemetry.deferredBusyCount

        let mem = Self.availableMemoryMegabytes()
        let thermalRank = Self.thermalRank(ProcessInfo.processInfo.thermalState)
        minAvailableMemoryMB = mem > 0 ? mem : Int.max
        peakThermalRank = thermalRank
        windowMinMemoryMB = minAvailableMemoryMB
        windowPeakThermalRank = thermalRank

        liveElapsedSeconds = 0
        liveRemainingSeconds = mode.plannedDurationSeconds.map { Int($0) }
        liveFPS = Double(maxFPS)
        liveActiveBullets = initialTelemetry.activeCount
        liveCacheHitPercent = 100
        liveSevereHitches = 0

        if originalIdleTimerDisabled == nil {
            originalIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        }
        if backgroundObserver == nil {
            backgroundObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isRunning else { return }
                    self.stop(completedNormally: false)
                }
            }
        }
        if installDisplayLink {
            let link = CADisplayLink(target: self, selector: #selector(handleDisplayLink(_:)))
            let maxFPSFloat = Float(max(maxFPS, 60))
            link.preferredFrameRateRange = CAFrameRateRange(
                minimum: maxFPSFloat, maximum: maxFPSFloat, preferred: maxFPSFloat)
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }

    @discardableResult
    func stop(completedNormally: Bool = false) -> DanmakuStabilityReport? {
        guard isRunning, let mode = activeMode else { return nil }
        displayLink?.invalidate()
        displayLink = nil
        if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
        backgroundObserver = nil
        if let originalIdleTimerDisabled { UIApplication.shared.isIdleTimerDisabled = originalIdleTimerDisabled }
        originalIdleTimerDisabled = nil
        DanmakuStabilityStressStore.shared.clear()

        let finalTimestamp = lastFrameTimestamp ?? windowStartTimestamp
        if finalTimestamp - windowStartTimestamp >= 1.0, !windowIntervals.isEmpty {
            flushWindow(at: finalTimestamp)
        }
        sampleTelemetryAndSystem()

        let elapsed: Double
        if let runStartTimestamp, let lastFrameTimestamp, lastFrameTimestamp > runStartTimestamp {
            elapsed = lastFrameTimestamp - runStartTimestamp
        } else {
            elapsed = max(0.1, Date().timeIntervalSince(runStartDate))
        }

        let sortedAll = allIntervals.sorted()
        let totalFrames = sortedAll.count
        let averageFrameSeconds = totalFrames > 0 ? sortedAll.reduce(0, +) / Double(totalFrames) : targetFrameDuration
        let averageFPS = totalFrames > 0 ? Double(totalFrames) / max(elapsed, 0.001) : 0
        let minWindowFPS = windows.map(\.fps).min() ?? averageFPS
        let avgMS = averageFrameSeconds * 1_000
        let p95MS = totalFrames > 0 ? sortedAll[min(totalFrames - 1, Int(Double(totalFrames) * 0.95))] * 1_000 : 0
        let p99MS = totalFrames > 0 ? sortedAll[min(totalFrames - 1, Int(Double(totalFrames) * 0.99))] * 1_000 : 0
        let maxMS = (sortedAll.last ?? 0) * 1_000
        let hitchRatioPromille = (hitchExcessSeconds / max(elapsed, 0.001)) * 1_000

        let latestTelemetry = activeRenderer?.telemetrySnapshot ?? lastSampledTelemetry
        let placedDelta = max(0, latestTelemetry.totalPlacedCount - baselineTelemetry.totalPlacedCount)
        let syncRasterDelta = max(0, latestTelemetry.syncRasterizationCount - baselineTelemetry.syncRasterizationCount)
        let prewarmDelta = max(0, latestTelemetry.backgroundPrewarmCount - baselineTelemetry.backgroundPrewarmCount)
        let resyncDelta = max(0, latestTelemetry.resyncCount - baselineTelemetry.resyncCount)
        let cacheHitRate: Double = placedDelta > 0
            ? max(0, min(100, (1.0 - Double(min(syncRasterDelta, placedDelta)) / Double(placedDelta)) * 100.0))
            : 100.0
        let avgActive = activeBulletsSampleCount > 0
            ? Double(activeBulletsSampleSum) / Double(activeBulletsSampleCount)
            : Double(latestTelemetry.activeCount)

        let verdict: DanmakuStabilityVerdict
        let summary: String
        if hangCount >= 1 || danmakuSevereHitchCount >= 3 || majorHitchCount >= 6 || hitchRatioPromille > 12.0
            || (placedDelta >= 20 && cacheHitRate < 85.0)
        {
            verdict = .fail
            summary = "检测到明显主线程阻塞或弹幕同步掉帧，建议结合 5 秒分段定位峰值阶段"
        } else if danmakuSevereHitchCount >= 1 || majorHitchCount >= 2 || hitchRatioPromille > 8.0
            || (placedDelta >= 10 && syncRasterDelta >= 4)
        {
            verdict = .warn
            summary = "整体较流畅，存在少量跨帧卡顿波动"
        } else if externalSevereHitchCount > 0 {
            verdict = .pass
            summary = "弹幕调度全程零卡顿（存在少量视频层 ProMotion VRR 帧步进波动）"
        } else {
            verdict = .pass
            summary = "帧率与弹幕调度全程稳定"
        }

        let summaryLog = String(
            format: "danmakuInspectSummary mode=%@ fps=%.1f minWindowFps=%.1f p95Ms=%.1f hitchPromille=%.2f micro=%d severe=%d hang=%d peak=%d hit=%.1f%%",
            mode.rawValue, averageFPS, minWindowFPS, p95MS, hitchRatioPromille,
            microHitchCount, severeHitchCount, hangCount, max(peakActiveBullets, latestTelemetry.activeCount), cacheHitRate)
        PlayerMetricsLog.record(.playbackHitch, metricsID: currentVideoID, message: summaryLog)

        let targetFPS = max(Int((1.0 / max(targetFrameDuration, 0.001)).rounded()), 60)
        let report = DanmakuStabilityReport(
            schemaVersion: 1,
            startedAt: runStartDate,
            finishedAt: Date(),
            elapsedSeconds: elapsed,
            mode: mode,
            status: completedNormally ? "completed" : "stoppedEarly",
            verdict: verdict,
            verdictSummary: summary,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-",
            buildNumber: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-",
            deviceModel: Self.hardwareIdentifier(),
            systemVersion: UIDevice.current.systemVersion,
            videoID: currentVideoID,
            videoQuality: currentQuality,
            playbackRate: currentPlaybackRate,
            presentationMode: currentPresentationMode,
            targetFPS: targetFPS,
            totalFrames: totalFrames,
            averageFPS: averageFPS,
            minimumWindowFPS: minWindowFPS,
            averageFrameMilliseconds: avgMS,
            p95FrameMilliseconds: p95MS,
            p99FrameMilliseconds: p99MS,
            maxFrameMilliseconds: maxMS,
            microHitchCount: microHitchCount,
            severeHitchCount: severeHitchCount,
            hangCount: hangCount,
            hitchTimeRatioPromille: hitchRatioPromille,
            maxDanmakuWorkMilliseconds: maxDanmakuWorkMilliseconds,
            danmakuSevereHitchCount: danmakuSevereHitchCount,
            externalSevereHitchCount: externalSevereHitchCount,
            majorHitchCount: majorHitchCount,
            peakActiveBullets: max(peakActiveBullets, latestTelemetry.activeCount),
            averageActiveBullets: avgActive,
            peakPooledLayers: max(peakPooledLayers, latestTelemetry.pooledCount),
            peakDeferredBusyCount: max(peakDeferredBusyCount, latestTelemetry.deferredBusyCount),
            placedBulletsDelta: placedDelta,
            syncRasterizationDelta: syncRasterDelta,
            backgroundPrewarmDelta: prewarmDelta,
            cacheHitRatePercent: cacheHitRate,
            resyncCountDelta: resyncDelta,
            minAvailableMemoryMB: minAvailableMemoryMB == Int.max ? -1 : minAvailableMemoryMB,
            peakThermalState: Self.thermalTitle(rank: peakThermalRank),
            windows: windows)

        Self.isSamplingActive = false
        Self.pendingDanmakuWorkSeconds = 0
        isRunning = false
        activeMode = nil
        trackedPlayerViewModel = nil
        DanmakuStabilityReportStore.shared.save(report)
        showCompletionBanner(report)
        return report
    }

    func recordFrameTimestampForTesting(
        _ timestamp: CFTimeInterval, targetTimestamp explicitTargetTimestamp: CFTimeInterval? = nil,
        targetDuration: CFTimeInterval
    ) {
        guard isRunning else { return }
        let frameDanmakuWorkMS = Self.pendingDanmakuWorkSeconds * 1_000
        Self.pendingDanmakuWorkSeconds = 0
        if warmupDelaySeconds > 0 {
            if let origin = warmupOriginTimestamp {
                if timestamp - origin < warmupDelaySeconds { return }
            } else {
                warmupOriginTimestamp = timestamp
                return
            }
        }
        maxDanmakuWorkMilliseconds = max(maxDanmakuWorkMilliseconds, frameDanmakuWorkMS)
        windowMaxDanmakuWorkMilliseconds = max(windowMaxDanmakuWorkMilliseconds, frameDanmakuWorkMS)
        if targetDuration > 0.001 { targetFrameDuration = targetDuration }
        let resolvedNextTarget = explicitTargetTimestamp ?? (timestamp + max(targetDuration, 0.001))
        guard let start = runStartTimestamp else {
            if warmupDelaySeconds > 0 {
                let freshBaseline = activeRenderer?.telemetrySnapshot ?? DanmakuRendererTelemetrySnapshot()
                baselineTelemetry = freshBaseline
                windowBaselineTelemetry = freshBaseline
                lastSampledTelemetry = freshBaseline
            }
            runStartTimestamp = timestamp
            lastFrameTimestamp = timestamp
            expectedNextFrameTimestamp = resolvedNextTarget
            previousExpectedDuration = max(resolvedNextTarget - timestamp, 0.001)
            lastSecondSampleTimestamp = timestamp
            windowStartTimestamp = timestamp
            return
        }
        if let prev = lastFrameTimestamp {
            let interval = max(0, timestamp - prev)
            allIntervals.append(interval)
            windowIntervals.append(interval)
        }
        if let expected = expectedNextFrameTimestamp {
            let lateness = max(0, timestamp - expected)
            let microLatenessThreshold = max(previousExpectedDuration * 0.5, 0.0045)
            if lateness > microLatenessThreshold {
                microHitchCount += 1
                windowMicroHitchCount += 1
                hitchExcessSeconds += lateness
                maxHitchLatenessSeconds = max(maxHitchLatenessSeconds, lateness)
                windowMaxLatenessSeconds = max(windowMaxLatenessSeconds, lateness)
            }
            if lateness > 0.026 {
                severeHitchCount += 1
                windowSevereHitchCount += 1
                if frameDanmakuWorkMS >= 4.0 {
                    danmakuSevereHitchCount += 1
                } else {
                    externalSevereHitchCount += 1
                }
            }
            if lateness > 0.042 {
                majorHitchCount += 1
            }
            if lateness > 0.250 {
                hangCount += 1
            }
        }
        lastFrameTimestamp = timestamp
        expectedNextFrameTimestamp = resolvedNextTarget
        previousExpectedDuration = max(resolvedNextTarget - timestamp, 0.001)

        if timestamp - lastSecondSampleTimestamp >= 1.0 {
            sampleTelemetryAndSystem()
            let elapsed = timestamp - start
            liveElapsedSeconds = Int(elapsed)
            if let planned = activeMode?.plannedDurationSeconds {
                liveRemainingSeconds = max(0, Int((planned - elapsed).rounded(.up)))
            } else {
                liveRemainingSeconds = nil
            }
            let recentCount = windowIntervals.count
            let recentElapsed = max(timestamp - windowStartTimestamp, 0.001)
            if recentCount > 0 { liveFPS = Double(recentCount) / recentElapsed }
            liveSevereHitches = severeHitchCount
            lastSecondSampleTimestamp = timestamp
        }

        if timestamp - windowStartTimestamp >= 5.0 {
            flushWindow(at: timestamp)
        }

        if let planned = activeMode?.plannedDurationSeconds, timestamp - start >= planned {
            _ = stop(completedNormally: true)
        }
    }

    @objc private func handleDisplayLink(_ link: CADisplayLink) {
        guard UIApplication.shared.applicationState == .active else { return }
        let target = max(link.targetTimestamp - link.timestamp, 0.001)
        recordFrameTimestampForTesting(link.timestamp, targetTimestamp: link.targetTimestamp, targetDuration: target)
    }

    private func sampleTelemetryAndSystem() {
        let current = activeRenderer?.telemetrySnapshot ?? lastSampledTelemetry
        lastSampledTelemetry = current
        peakActiveBullets = max(peakActiveBullets, current.activeCount)
        windowPeakActiveBullets = max(windowPeakActiveBullets, current.activeCount)
        peakPooledLayers = max(peakPooledLayers, current.pooledCount)
        peakDeferredBusyCount = max(peakDeferredBusyCount, current.deferredBusyCount)
        windowDeferredBusyPeak = max(windowDeferredBusyPeak, current.deferredBusyCount)
        activeBulletsSampleSum += current.activeCount
        activeBulletsSampleCount += 1

        let mem = Self.availableMemoryMegabytes()
        if mem > 0 {
            minAvailableMemoryMB = min(minAvailableMemoryMB, mem)
            windowMinMemoryMB = min(windowMinMemoryMB, mem)
        }
        let rank = Self.thermalRank(ProcessInfo.processInfo.thermalState)
        peakThermalRank = max(peakThermalRank, rank)
        windowPeakThermalRank = max(windowPeakThermalRank, rank)

        liveActiveBullets = current.activeCount
        let placed = max(0, current.totalPlacedCount - baselineTelemetry.totalPlacedCount)
        let syncRaster = max(0, current.syncRasterizationCount - baselineTelemetry.syncRasterizationCount)
        if placed > 0 {
            let hit = max(0, min(100, Int(((1.0 - Double(min(syncRaster, placed)) / Double(placed)) * 100).rounded())))
            liveCacheHitPercent = hit
        } else {
            liveCacheHitPercent = 100
        }
    }

    private func flushWindow(at timestamp: CFTimeInterval) {
        let baseStart = runStartTimestamp ?? windowStartTimestamp
        let duration = max(timestamp - windowStartTimestamp, 0.001)
        let sorted = windowIntervals.sorted()
        let count = sorted.count
        let fps = Double(count) / duration
        let p95 = count > 0 ? sorted[min(count - 1, Int(Double(count) * 0.95))] * 1_000 : 0
        let maxMS = (sorted.last ?? 0) * 1_000
        let current = activeRenderer?.telemetrySnapshot ?? lastSampledTelemetry
        let placedDelta = max(0, current.totalPlacedCount - windowBaselineTelemetry.totalPlacedCount)
        let syncDelta = max(0, current.syncRasterizationCount - windowBaselineTelemetry.syncRasterizationCount)
        let prewarmDelta = max(0, current.backgroundPrewarmCount - windowBaselineTelemetry.backgroundPrewarmCount)
        windowIndex += 1
        let sample = DanmakuStabilityWindowSample(
            index: windowIndex,
            startOffsetSeconds: max(0, windowStartTimestamp - baseStart),
            endOffsetSeconds: max(0, timestamp - baseStart),
            fps: fps,
            p95FrameMilliseconds: p95,
            maxFrameMilliseconds: maxMS,
            microHitchCount: windowMicroHitchCount,
            severeHitchCount: windowSevereHitchCount,
            peakActiveBullets: max(windowPeakActiveBullets, current.activeCount),
            placedDelta: placedDelta,
            syncRasterDelta: syncDelta,
            prewarmDelta: prewarmDelta,
            deferredBusyPeak: max(windowDeferredBusyPeak, current.deferredBusyCount),
            availableMemoryMB: windowMinMemoryMB == Int.max ? -1 : windowMinMemoryMB,
            thermalState: Self.thermalTitle(rank: windowPeakThermalRank),
            maxDanmakuWorkMilliseconds: windowMaxDanmakuWorkMilliseconds)
        windows.append(sample)
        windowStartTimestamp = timestamp
        windowIntervals.removeAll(keepingCapacity: true)
        windowMicroHitchCount = 0
        windowSevereHitchCount = 0
        windowMaxLatenessSeconds = 0
        windowMaxDanmakuWorkMilliseconds = 0
        windowBaselineTelemetry = current
        windowPeakActiveBullets = current.activeCount
        windowDeferredBusyPeak = current.deferredBusyCount
        windowMinMemoryMB = Self.availableMemoryMegabytes()
        if windowMinMemoryMB <= 0 { windowMinMemoryMB = Int.max }
        windowPeakThermalRank = Self.thermalRank(ProcessInfo.processInfo.thermalState)
    }

    private func showCompletionBanner(_ report: DanmakuStabilityReport) {
        recentCompletionBannerReport = report
        bannerClearTask?.cancel()
        bannerClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, !Task.isCancelled else { return }
            self.recentCompletionBannerReport = nil
        }
    }

    private func resolvedPresentationMode() -> String {
        guard let bounds = activeScreen()?.bounds, bounds.width > 0, bounds.height > 0 else { return "-" }
        return bounds.width > bounds.height ? "横屏" : "竖屏"
    }

    private func activeScreen() -> UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
    }

    private static func availableMemoryMegabytes() -> Int {
        let bytes = os_proc_available_memory()
        return bytes > 0 ? Int(bytes / (1024 * 1024)) : -1
    }

    private static func thermalRank(_ state: ProcessInfo.ThermalState) -> Int {
        switch state {
        case .nominal: 0
        case .fair: 1
        case .serious: 2
        case .critical: 3
        @unknown default: 0
        }
    }

    private static func thermalTitle(rank: Int) -> String {
        switch rank {
        case 0: "nominal"
        case 1: "fair"
        case 2: "serious"
        case 3: "critical"
        default: "unknown"
        }
    }

    private static func hardwareIdentifier() -> String {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}

struct DanmakuStabilityFloatingHUD: View {
    let contentInsets: EdgeInsets
    let isLandscape: Bool
    @ObservedObject private var inspector = DanmakuStabilityInspector.shared
    @State private var didCopy = false

    var body: some View {
        if inspector.isRunning || inspector.recentCompletionBannerReport != nil {
            VStack {
                HStack {
                    Spacer(minLength: 0)
                    if inspector.isRunning {
                        runningPill
                    } else if let report = inspector.recentCompletionBannerReport {
                        completionPill(report)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, max(contentInsets.top, isLandscape ? 14 : 8) + 6)
            .padding(.trailing, max(contentInsets.trailing, isLandscape ? 18 : 10))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
    }

    private var runningPill: some View {
        HStack(spacing: 8) {
            Circle().fill(.red).frame(width: 7, height: 7)
            Text(runningSummaryText)
                .font(.caption2.monospacedDigit().weight(.medium))
                .foregroundStyle(.white)
                .lineLimit(1)
            Button("结束") {
                _ = inspector.stop(completedNormally: false)
            }
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.white.opacity(0.18), in: Capsule())
            .foregroundStyle(.white)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.black.opacity(0.72), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6))
    }

    private func completionPill(_ report: DanmakuStabilityReport) -> some View {
        HStack(spacing: 8) {
            Text(report.verdict.badgeLabel)
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(verdictColor(report.verdict), in: Capsule())
                .foregroundStyle(.white)
            Text(
                String(
                    format: "均%.0ffps · 峰值%d · 命中%.0f%%",
                    report.averageFPS, report.peakActiveBullets, report.cacheHitRatePercent)
            )
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.white)
            .lineLimit(1)
            Button(didCopy ? "已复制" : "复制报告") {
                UIPasteboard.general.string = report.exportText
                didCopy = true
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    didCopy = false
                }
            }
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.white.opacity(0.18), in: Capsule())
            .foregroundStyle(.white)
            .buttonStyle(.plain)
            Button {
                inspector.dismissCompletionBanner()
            } label: {
                Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.75))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.black.opacity(0.78), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6))
    }

    private var runningSummaryText: String {
        let elapsed = inspector.liveElapsedSeconds
        let mm = elapsed / 60
        let ss = elapsed % 60
        let clockText = String(format: "%02d:%02d", mm, ss)
        return "巡检 \(clockText) · \(Int(inspector.liveFPS.rounded()))fps · 同屏\(inspector.liveActiveBullets) · 命中\(inspector.liveCacheHitPercent)% · 卡顿\(inspector.liveSevereHitches)"
    }

    private func verdictColor(_ verdict: DanmakuStabilityVerdict) -> Color {
        switch verdict {
        case .pass: .green
        case .warn: .orange
        case .fail: .red
        }
    }
}

struct DanmakuStabilityDiagnosticsPage: View {
    var detailViewModel: VideoDetailViewModel? = nil
    var playerViewModel: PlayerStateViewModel? = nil
    var usesLandscapePanel: Bool = false
    var onStartAutoClose: (() -> Void)? = nil

    @ObservedObject private var inspector = DanmakuStabilityInspector.shared
    @ObservedObject private var reportStore = DanmakuStabilityReportStore.shared
    @State private var didCopyReport = false
    @State private var expandsWindowDetails = false

    var body: some View {
        List {
            if let playerViewModel {
                Section("启动弹幕巡检") {
                    if inspector.isRunning {
                        LabeledContent("当前模式", value: inspector.activeMode?.title ?? "-")
                        LabeledContent("已运行", value: "\(inspector.liveElapsedSeconds) 秒")
                        LabeledContent("实时帧率", value: "\(Int(inspector.liveFPS.rounded())) fps")
                        LabeledContent("当前同屏弹幕", value: "\(inspector.liveActiveBullets) 条")
                        LabeledContent("预热缓存命中率", value: "\(inspector.liveCacheHitPercent)%")
                        LabeledContent("明显卡顿 (>34ms)", value: "\(inspector.liveSevereHitches) 次")
                        Button("结束并生成报告", role: .destructive) {
                            _ = inspector.stop(completedNormally: false)
                        }
                    } else {
                        ForEach(DanmakuStabilityInspectMode.allCases) { mode in
                            Button {
                                inspector.start(
                                    mode: mode, detailViewModel: detailViewModel, playerViewModel: playerViewModel,
                                    warmupDelaySeconds: onStartAutoClose != nil ? 0.6 : 0)
                                onStartAutoClose?()
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(mode.title)
                                    Text(modeDescription(mode)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }

            if let report = reportStore.latestReport {
                Section("最近一次巡检报告") {
                    HStack {
                        Text("稳定性结论")
                        Spacer()
                        Text(report.verdict.title)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(verdictColor(report.verdict).opacity(0.18), in: Capsule())
                            .foregroundStyle(verdictColor(report.verdict))
                    }
                    Text(report.verdictSummary).font(.footnote).foregroundStyle(.secondary)
                    LabeledContent("模式与时长", value: "\(report.mode.shortTitle) · \(String(format: "%.1fs", report.elapsedSeconds))")
                    LabeledContent(
                        "平均 / 最低窗口帧率",
                        value: String(format: "%.1f / %.1f fps (%dHz)", report.averageFPS, report.minimumWindowFPS, report.targetFPS))
                    LabeledContent(
                        "帧耗时 P95 / P99 / max",
                        value: String(
                            format: "%.1f / %.1f / %.1f ms",
                            report.p95FrameMilliseconds, report.p99FrameMilliseconds, report.maxFrameMilliseconds))
                    LabeledContent("卡顿耗时占比", value: String(format: "%.2f ‰", report.hitchTimeRatioPromille))
                    LabeledContent(
                        "微掉帧 / 明显卡顿 / 停顿",
                        value: "\(report.microHitchCount) / \(report.severeHitchCount) / \(report.hangCount)")
                    LabeledContent(
                        "同屏弹幕峰值 / 均值",
                        value: "\(report.peakActiveBullets) / \(String(format: "%.1f", report.averageActiveBullets)) 条")
                    LabeledContent(
                        "累计上屏 / 限流 / 重同步",
                        value: "\(report.placedBulletsDelta) / \(report.peakDeferredBusyCount) / \(report.resyncCountDelta)")
                    LabeledContent(
                        "缓存命中率 (预热 / 同步)",
                        value: String(
                            format: "%.1f%% (%d / %d)",
                            report.cacheHitRatePercent, report.backgroundPrewarmDelta, report.syncRasterizationDelta))
                    LabeledContent(
                        "最低内存 / 最高温控",
                        value: "\(report.minAvailableMemoryMB) MB · \(report.peakThermalState)")
                    Button {
                        UIPasteboard.general.string = report.exportText
                        didCopyReport = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.5))
                            didCopyReport = false
                        }
                    } label: {
                        Label(
                            didCopyReport ? "已复制完整巡检报告" : "复制完整巡检报告（含 JSON）",
                            systemImage: didCopyReport ? "checkmark" : "doc.on.doc")
                    }
                    ShareLink(item: report.exportText) {
                        Label("分享巡检报告", systemImage: "square.and.arrow.up")
                    }
                    if !report.windows.isEmpty {
                        DisclosureGroup("5 秒分段明细（共 \(report.windows.count) 段）", isExpanded: $expandsWindowDetails) {
                            ForEach(report.windows) { w in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(
                                        String(
                                            format: "#%02d [%.0f-%.0fs] %.1ffps · P95 %.1fms · 同屏峰值 %d",
                                            w.index, w.startOffsetSeconds, w.endOffsetSeconds,
                                            w.fps, w.p95FrameMilliseconds, w.peakActiveBullets)
                                    ).font(.caption.monospacedDigit())
                                    Text(
                                        "微掉帧 \(w.microHitchCount) · 明显 \(w.severeHitchCount) · 上屏 \(w.placedDelta) · 同步光栅化 \(w.syncRasterDelta) · \(w.thermalState)"
                                    ).font(.caption2).foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }
            } else {
                Section("最近一次巡检报告") {
                    Text("暂无弹幕巡检报告。可在视频播放器的「播放设置 → 弹幕稳定性巡检」中启动真实视频巡检或高密压测。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let err = reportStore.persistenceError {
                Section {
                    Text(err).font(.footnote).foregroundStyle(.orange)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(usesLandscapePanel ? .hidden : .automatic)
    }

    private func modeDescription(_ mode: DanmakuStabilityInspectMode) -> String {
        switch mode {
        case .realVideo60s: "自动记录当前视频 60 秒真实播放下的帧率、微掉帧与预热命中率"
        case .realVideo180s: "连续监测 3 分钟，覆盖温控与长时内存稳定性"
        case .continuousManual: "不限时长持续采样，点右上角悬浮条「结束」即可出报告"
        case .syntheticStress60s: "注入 ~22条/秒（全屏不限条数）高密弹幕墙压测 60 秒"
        }
    }

    private func verdictColor(_ verdict: DanmakuStabilityVerdict) -> Color {
        switch verdict {
        case .pass: .green
        case .warn: .orange
        case .fail: .red
        }
    }
}
