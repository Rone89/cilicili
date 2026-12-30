import AVFoundation
import Combine
import Darwin
import Foundation
import QuartzCore
import SwiftUI
import UIKit
import os

@MainActor enum PlaybackDiagnosticsExperiment {
    static var constrainedHighHDR = false
    static var forceDanmakuLoadShedding = false
    static var skipCommentLoading = false
    nonisolated(unsafe) static var forceNonStreamingRanges = false
    static var onDisplayPolicyChange: (() -> Void)?
    static func reset() {
        constrainedHighHDR = false
        forceDanmakuLoadShedding = false
        forceNonStreamingRanges = false
        skipCommentLoading = false
    }
}

@MainActor final class PlaybackHitchMonitor: NSObject {
    static let shared = PlaybackHitchMonitor()
    private struct Context {
        let metricsID: String
        let quality: Int?
        let dynamicRange: String
    }
    private let windowDuration: CFTimeInterval = 5
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var windowStart: CFTimeInterval = 0
    private var intervals: [Double] = []
    private var longGapCount = 0
    private var currentTargetSeconds: CFTimeInterval = 1.0 / 60.0
    private var ownerID: ObjectIdentifier?
    private var danmakuItemCount = 0
    private var danmakuEnabled = false
    private var selfTestPhase = "-"
    private var networkSnapshotProvider: (() -> (bytes: Int, active: Int, peak: Int))?
    private var lastNetworkBytes = 0
    private var context: Context?
    var isMonitoringActive: Bool { displayLink != nil }
    static func shouldMonitor(isPerformanceOverlayEnabled: Bool, isSelfTestRequested: Bool) -> Bool {
        isPerformanceOverlayEnabled || isSelfTestRequested
    }
    private override init() { super.init() }
    func start(owner: AnyObject, metricsID: String, quality: Int?, dynamicRange: BiliVideoDynamicRange,
        userDefaults: UserDefaults = .standard, isSelfTestRequested: Bool = PlaybackHitchSelfTest.isRequested) {
        let isOverlayEnabled = userDefaults.bool(forKey: LibraryStore.playerPerformanceOverlayEnabledKey)
        guard
            Self.shouldMonitor(isPerformanceOverlayEnabled: isOverlayEnabled, isSelfTestRequested: isSelfTestRequested)
        else {
            if ownerID == ObjectIdentifier(owner) { stop(owner: owner) }
            return }
        let nextContext = Context(metricsID: metricsID, quality: quality, dynamicRange: dynamicRange.rawValue)
        let nextOwnerID = ObjectIdentifier(owner)
        if displayLink != nil {
            if ownerID != nextOwnerID {
                ownerID = nextOwnerID
                context = nextContext
                resetWindow(at: CACurrentMediaTime())
            } else { context = nextContext }
            return }
        ownerID = nextOwnerID
        context = nextContext
        resetWindow(at: CACurrentMediaTime())
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }
    func stopIfMonitoringDisabled(
        userDefaults: UserDefaults = .standard, isSelfTestRequested: Bool = PlaybackHitchSelfTest.isRequested) {
        let isOverlayEnabled = userDefaults.bool(forKey: LibraryStore.playerPerformanceOverlayEnabledKey)
        if !Self.shouldMonitor(isPerformanceOverlayEnabled: isOverlayEnabled, isSelfTestRequested: isSelfTestRequested)
        {
            stopAll()
        }
    }
    func updateDanmakuContext(itemCount: Int, isEnabled: Bool) {
        danmakuItemCount = itemCount
        danmakuEnabled = isEnabled
    }
    func setSelfTestPhase(_ phase: String) { selfTestPhase = phase }
    func setNetworkSnapshotProvider(_ provider: (() -> (bytes: Int, active: Int, peak: Int))?) {
        networkSnapshotProvider = provider
        lastNetworkBytes = 0
    }
    func stop(owner: AnyObject) {
        if ownerID == ObjectIdentifier(owner) { stopAll() }
    }
    private func stopAll() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = nil
        windowStart = 0
        intervals.removeAll(keepingCapacity: false)
        longGapCount = 0
        ownerID = nil
        context = nil
    }
    @objc private func tick(_ link: CADisplayLink) {
        let timestamp = link.timestamp
        currentTargetSeconds = max(link.targetTimestamp - link.timestamp, 0.001)
        guard UIApplication.shared.applicationState == .active else {
            resetWindow(at: timestamp)
            return }
        if let lastTimestamp {
            let interval = timestamp - lastTimestamp
            if interval > 0.5 { longGapCount += 1 } else { intervals.append(interval) }
        }
        lastTimestamp = timestamp
        guard timestamp - windowStart >= windowDuration else { return }
        guard !intervals.isEmpty || longGapCount > 0 else {
            resetWindow(at: timestamp)
            return }
        publish(at: timestamp)
    }
    private func resetWindow(at timestamp: CFTimeInterval) {
        lastTimestamp = nil
        windowStart = timestamp
        intervals.removeAll(keepingCapacity: true)
        longGapCount = 0
    }
    private func publish(at timestamp: CFTimeInterval) {
        guard let context else { return }
        let sorted = intervals.sorted()
        let count = sorted.count
        let averageMilliseconds = count > 0 ? sorted.reduce(0, +) / Double(count) * 1_000 : 0
        let p95Milliseconds = count > 0 ? sorted[min(count - 1, Int(Double(count) * 0.95))] * 1_000 : 0
        let maxMilliseconds = (sorted.last ?? 0) * 1_000
        let targetSeconds = expectedFrameDuration()
        let hitchCount = sorted.filter { $0 > max(targetSeconds * 1.8, 0.034) }.count
        let framesPerSecond = Double(count) / max(timestamp - windowStart, 0.001)
        let screen = activeScreen()
        let edrHeadroom = screen.map { String(format: "%.2f", $0.currentEDRHeadroom) } ?? "-"
        let potentialEDRHeadroom = screen.map { String(format: "%.2f", $0.potentialEDRHeadroom) } ?? "-"
        let networkSnapshot = networkSnapshotProvider?()
        let downloadedBytes = max((networkSnapshot?.bytes ?? 0) - lastNetworkBytes, 0)
        if let networkSnapshot { lastNetworkBytes = networkSnapshot.bytes }
        let dmTelemetry = DanmakuStabilityInspector.shared.currentTelemetrySnapshot()
        let message = "hdrPlaybackHitch q=\(context.quality.map(String.init) ?? "-") range=\(context.dynamicRange)"
            + " fps=\(String(format: "%.1f", framesPerSecond)) frames=\(count) longGaps=\(longGapCount)"
            + " avgMs=\(String(format: "%.1f", averageMilliseconds))"
            + " p95Ms=\(String(format: "%.1f", p95Milliseconds)) maxMs=\(String(format: "%.1f", maxMilliseconds))"
            + " hitches=\(hitchCount) targetMs=\(String(format: "%.1f", targetSeconds * 1_000))"
            + " edr=\(edrHeadroom) potentialEDR=\(potentialEDRHeadroom) dlBytes=\(downloadedBytes)"
            + " netActive=\(networkSnapshot?.active ?? -1) netPeak=\(networkSnapshot?.peak ?? -1)"
            + " danmaku=\(danmakuItemCount) danmakuOn=\(danmakuEnabled) phase=\(selfTestPhase)"
            + " dmActive=\(dmTelemetry.activeCount) dmSyncRaster=\(dmTelemetry.syncRasterizationCount) dmPrewarm=\(dmTelemetry.backgroundPrewarmCount)"
            + " memMB=\(availableMemoryMegabytes()) thermal=\(thermalTitle(ProcessInfo.processInfo.thermalState))"
        PlayerMetricsLog.record(.playbackHitch, metricsID: context.metricsID, message: message)
        resetWindow(at: timestamp)
    }
    private func expectedFrameDuration() -> Double {
        if currentTargetSeconds > 0.001 { return currentTargetSeconds }
        return 1.0 / Double(max(activeScreen()?.maximumFramesPerSecond ?? 60, 60))
    }
    private func activeScreen() -> UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
    }
    private func availableMemoryMegabytes() -> Int {
        let bytes = os_proc_available_memory()
        return bytes > 0 ? Int(bytes / (1024 * 1024)) : -1
    }
    private func thermalTitle(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }
}

@MainActor enum VideoDetailPlaybackLocator { static weak var currentViewModel: VideoDetailViewModel? }

@MainActor final class PlaybackHitchSelfTest {
    static let shared = PlaybackHitchSelfTest()
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("--hitch-self-test") }
    private var hasStarted = false
    private var libraryStore: LibraryStore?
    private let phaseDuration: TimeInterval = 20
    private let phaseCount = 6
    private init() {}
    func startIfRequested(libraryStore: LibraryStore) {
        guard Self.isRequested, !hasStarted else { return }
        hasStarted = true
        self.libraryStore = libraryStore
        Task { [weak self] in await self?.run() }
    }
    private func run() async {
        mark("waiting")
        guard let viewModel = await poll(timeout: 45, check: { VideoDetailPlaybackLocator.currentViewModel }) else {
            mark("failed reason=noViewModel")
            return }
        guard await waitForPlayback(viewModel, timeout: 30) else {
            mark("failed reason=noPlayback")
            return }
        let mode = Self.argumentValue(after: "--hitch-mode") ?? "off"
        PlaybackDiagnosticsExperiment.reset()
        libraryStore?.setDanmakuEnabled(false)
        viewModel.isDanmakuEnabled = false
        if mode == "nostream" {
            PlaybackDiagnosticsExperiment.forceNonStreamingRanges = true
        } else if mode == "nocomment" { PlaybackDiagnosticsExperiment.skipCommentLoading = true }
        let targetQuality = (mode == "sdr" || mode == "nostream" || mode == "nocomment") ? 112 : 125
        if let variant = await poll(timeout: 20, intervalNanoseconds: 500_000_000,
            check: { viewModel.playVariants.first { $0.quality == targetQuality && $0.isPlayable } }) {
            viewModel.selectPlayVariant(variant)
        }
        _ = await waitForPlayback(viewModel, timeout: 25)
        if let progressText = Self.argumentValue(after: "--hitch-progress"), let progress = Double(progressText) {
            viewModel.stablePlayerViewModel?.seek(to: min(max(progress, 0), 0.98))
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        for index in 1...phaseCount {
            await runPhase("\(mode)_\(index)", scroll: mode == "sdr" && index > phaseCount - 2)
        }
        mark("done mode=\(mode)")
        PlaybackDiagnosticsExperiment.reset()
        PlaybackHitchMonitor.shared.setSelfTestPhase("-")
    }
    private func runPhase(_ name: String, scroll: Bool) async {
        PlaybackHitchMonitor.shared.setSelfTestPhase(name)
        mark("\(name)_measuring")
        if scroll {
            await DetailScrollDriver.scroll(duration: phaseDuration)
        } else { try? await Task.sleep(nanoseconds: UInt64(phaseDuration * 1_000_000_000)) }
        mark("\(name)_end")
        PlaybackHitchMonitor.shared.setSelfTestPhase("-")
    }
    private static func argumentValue(after flag: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
    private func waitForPlayback(_ viewModel: VideoDetailViewModel, timeout: TimeInterval) async -> Bool {
        await poll(timeout: timeout) {
            viewModel.stablePlayerViewModel?.hasPresentedPlayback == true ? true : nil
        } != nil
    }
    private func poll<T>(timeout: TimeInterval, intervalNanoseconds: UInt64 = 250_000_000, check: () -> T?
    ) async -> T? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let value = check() { return value }
            try? await Task.sleep(nanoseconds: intervalNanoseconds)
        }
        return nil
    }
    private func mark(_ name: String) {
        PlayerMetricsLog.record(.manifestStage, metricsID: "hitchSelfTest", message: "selfTestPhase=\(name)")
    }
}

@MainActor private enum DetailScrollDriver {
    static func scroll(duration: TimeInterval) async {
        guard let scrollView = mainScrollView() else { return }
        let end = Date().addingTimeInterval(duration)
        var offset = scrollView.contentOffset.y
        var direction: CGFloat = 1
        while Date() < end {
            let lowerBound = -scrollView.adjustedContentInset.top
            let upperBound = max(
                scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom,
                lowerBound)
            if offset >= upperBound - 20 { direction = -1 }
            if offset <= lowerBound + 20 { direction = 1 }
            offset = min(max(offset + direction * 300, lowerBound), upperBound)
            UIView.animate(withDuration: 0.30, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) {
                scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: offset), animated: false)
            }
            try? await Task.sleep(nanoseconds: 320_000_000)
        }
    }
    private static func mainScrollView() -> UIScrollView? {
        var candidates: [UIScrollView] = []
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows where !window.isHidden {
                collectScrollViews(in: window, into: &candidates)
            }
        }
        return candidates.filter { scrollView in
            scrollView.window != nil && scrollView.bounds.height > 200
                && scrollView.contentSize.height > scrollView.bounds.height * 1.2
        }.max { lhs, rhs in lhs.bounds.width * lhs.bounds.height < rhs.bounds.width * rhs.bounds.height }
    }
    private static func collectScrollViews(in view: UIView, into candidates: inout [UIScrollView]) {
        if let scrollView = view as? UIScrollView { candidates.append(scrollView) }
        for subview in view.subviews { collectScrollViews(in: subview, into: &candidates) }
    }
}

@MainActor final class PlayerPerformanceSessionObserver: ObservableObject {
    @Published private(set) var session: PlayerPerformanceSession?
    private let store: PlayerPerformanceStore
    private let refreshDelayNanoseconds: UInt64
    private var metricsID: String?
    private var pendingRefreshTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    init(metricsID: String?, refreshDelayNanoseconds: UInt64 = 120_000_000) {
        let store = PlayerPerformanceStore.shared
        self.metricsID = metricsID?.isEmpty == false ? metricsID : nil
        self.refreshDelayNanoseconds = refreshDelayNanoseconds
        self.store = store
        refreshNow()
        store.updates.filter { [weak self] update in
            guard let metricsID = self?.metricsID else { return true }
            return update.metricsID == nil || update.metricsID == metricsID
        }.sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &cancellables)
    }
    func updateContext(metricsID: String?) {
        let normalizedMetricsID = metricsID?.isEmpty == false ? metricsID : nil
        guard normalizedMetricsID != self.metricsID else { return }
        self.metricsID = normalizedMetricsID
        refreshNow()
    }
    private func scheduleRefresh() {
        guard pendingRefreshTask == nil else { return }
        pendingRefreshTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.refreshDelayNanoseconds)
            guard !Task.isCancelled else { return }
            self.pendingRefreshTask = nil
            self.refreshNow()
        }
    }
    private func refreshNow() {
        let nextSession = metricsID.map { store.session(for: $0) } ?? store.mostRecentSession()
        if session != nextSession { session = nextSession }
    }
    deinit { pendingRefreshTask?.cancel() }
}

nonisolated enum PlaybackRecoveryTestScenario: String, Codable, CaseIterable, Sendable {
    case pause5, pause30, pause120, nearbySeek, distantSeek, pausedSeek, continuousSeek
    case immediateResume, rapidTogglePlaying, rapidTogglePaused, deactivatedImmediatePause
    var title: String {
        switch self {
        case .pause5: "暂停5秒后恢复"
        case .pause30: "暂停30秒后恢复"
        case .pause120: "暂停120秒后恢复"
        case .nearbySeek: "近距离跳转"
        case .distantSeek: "远距离跳转"
        case .pausedSeek: "暂停中跳转"
        case .continuousSeek: "连续跳转"
        case .immediateResume: "暂停后立即播放"
        case .rapidTogglePlaying: "反复切换后保持播放"
        case .rapidTogglePaused: "反复切换后保持暂停"
        case .deactivatedImmediatePause: "停用完成后播放再立即暂停"
        }
    }
    var pauseSeconds: Double? {
        switch self {
        case .pause5: 5
        case .pause30: 30
        case .pause120: 120
        default: nil
        }
    }
    var isRapidToggle: Bool { self == .immediateResume || self == .rapidTogglePlaying || self == .rapidTogglePaused }
}

nonisolated struct PlaybackRecoveryTestCommand: Codable, Equatable, Sendable {
    let action: String
    let startedMilliseconds, durationMilliseconds: Double
    let audioDeactivationPending: Bool?
    var isPlayingAfterCommand: Bool? = nil
    var wantsPlaybackAfterCommand: Bool? = nil
}

nonisolated struct PlaybackRecoveryTestMetric: Codable, Equatable, Sendable {
    let kind: String
    let receivedMilliseconds: Double
    let fields: [String: String]
    static func parse(kind: String, message: String, receivedMilliseconds: Double) -> Self? {
        guard receivedMilliseconds.isFinite, receivedMilliseconds >= 0 else { return nil }
        guard ["manualResume", "seek", "seekRecovery", "failure"].contains(kind) else { return nil }
        if kind == "seek", message.hasPrefix("scrub ") || message.contains("bufferReady") { return nil }
        let keys: Set<String> = [
            "stage", "sampleID", "sampleBuild", "mode", "networkClass", "targetLoadedRange", "loadedAheadSeconds",
            "requestedTargetSeconds", "pauseToPlay", "playToTransport", "playToFrame", "pauseToFrame", "total",
            "engine", "source", "recovered", "frameTime", "sampleInterval", "sampleGap", "maxSampleGap", "target",
            "progress", "budget", "baselineFrame", "audioDeactivationMs", "succeeded", ]
        let numericKeys: Set<String> = [
            "loadedAheadSeconds", "requestedTargetSeconds", "pauseToPlay", "playToTransport", "playToFrame",
            "pauseToFrame", "total", "engine", "frameTime", "sampleInterval", "sampleGap", "maxSampleGap", "target",
            "progress", "budget", "baselineFrame", "audioDeactivationMs", ]
        var fields: [String: String] = [:]
        for token in message.split(whereSeparator: \.isWhitespace) {
            let pair = token.split(separator: "=", maxSplits: 1)
            guard pair.count == 2, keys.contains(String(pair[0])) else { continue }
            let value = String(pair[1])
            guard value.count <= 96,
                value.allSatisfy({ $0.asciiValue != nil && ($0.isLetter || $0.isNumber || "._-:".contains($0)) }),
                !value.contains("://") else { continue }
            let key = String(pair[0])
            if numericKeys.contains(key), value != "-" {
                let numberText = value.hasSuffix("ms")
                    ? String(value.dropLast(2)) : value.hasSuffix("s") ? String(value.dropLast()) : value
                guard let number = Double(numberText), number.isFinite, number >= 0 else { continue }
            }
            fields[key] = value
        }
        if kind == "seek" || kind == "seekRecovery", let first = message.split(whereSeparator: \.isWhitespace).first,
            first.count <= 64,
            first.allSatisfy({ $0.asciiValue != nil && ($0.isLetter || $0.isNumber || "_-".contains($0)) }) {
            fields["action"] = String(first)
        }
        if kind == "failure" { fields = ["reason": "playerReportedFailure"] }
        return fields.isEmpty ? nil : Self(kind: kind, receivedMilliseconds: receivedMilliseconds, fields: fields)
    }
}

nonisolated struct PlaybackRecoveryTestTrial: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let scenario: PlaybackRecoveryTestScenario
    let repetition: Int
    var outcome = "running"
    var requestedPauseSeconds, actualPauseMilliseconds, pauseCommandMilliseconds, pauseHoldMilliseconds: Double?
    var playCommandMilliseconds: Double?
    var seekCommandMilliseconds: [Double]?
    var commands: [PlaybackRecoveryTestCommand]?
    var targetProgresses: [Double] = []
    var metrics: [PlaybackRecoveryTestMetric] = []
    var checks: [String: Bool] = [:]
    var reason: String?
}

nonisolated struct PlaybackRecoveryTestReport: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let runID: UUID
    let startedAt: Date
    var endedAt: Date?
    var status: String
    let context: [String: String]
    let plannedTrialCount: Int
    var trials: [PlaybackRecoveryTestTrial]
    var reason: String?
    let limits: [String]
    init(context: [String: String], plannedTrialCount: Int) {
        schemaVersion = 4
        runID = UUID()
        startedAt = Date()
        status = "running"
        self.context = context
        self.plannedTrialCount = plannedTrialCount
        trials = []
        limits = ["Semantic pause/play/native-progress commands; not synthetic touch gestures.",
            "Existing sampled video-output/seek-state evidence; not display presentation or audible-output measurement.",
            "Loaded ranges do not establish disk-cache hits or CDN availability.",
            "receivedMilliseconds is recorder receipt time, not a recovery latency; use the named timing fields.",
            "Superseded continuous-seek metrics are retained; only the last requested target determines completion.",
            "Automatic preparation seeks warm buffers; classify actual evidence, never assume a cold-cache trial.",
            "Observed means required evidence was collected, not that latency or visual/audio quality passed.",
            "Retry/rebuild total timings are attempt-relative and may not include the original seek command.",
            "A paused-resume recovery total starts at the subsequent play request, not at the earlier paused seek.",
            "Command durations measure synchronous API work, not display or audible output. actualPauseMilliseconds includes pause command work; pauseHoldMilliseconds begins after the pause command returns.",
            "From Build 49, audioDeactivationMs measures the background audio-session call; it is not part of pauseCommandMilliseconds and may be recorded after a play request with the original pause sampleID.",
            "The deactivatedImmediatePause trial waits for known idle deactivation, then issues play and pause without an async suspension. Observed requires actual playing immediately after play, both commands starting with no pending deactivation, and a subsequent paused hold. Missing coverage is not success.",
            "Immediate resume has no scheduled hold; repeated toggles use 20ms spacing. Observed requires a play command while audio deactivation is pending, and evidence for the final intent only. Pending includes queued work; it is not proof of a system call executing concurrently.",
        ]
    }
    var exportText: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(self) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

struct PlaybackRecoveryTestObservation {
    var available = false
    var currentTime: Double = 0
    var duration: Double = 0
    var isPlaying = false
    var wantsPlayback = false
    var isSeeking = false
    var isBuffering = false
    var audioDeactivationPending: Bool?
    var issue: String?
    var sourceIdentity = ""
    var networkClass = "unknown"
}

@MainActor protocol PlaybackRecoveryTestDriving: AnyObject {
    var observation: PlaybackRecoveryTestObservation { get }
    var reportContext: [String: String] { get }
    var onMetric: (@MainActor (String, String) -> Void)? { get set }
    var onInterrupt: (@MainActor (String) -> Void)? { get set }
    func setTestingActive(_ active: Bool)
    func pause()
    func play()
    func seek(to progress: Double)
}

@MainActor struct PlaybackRecoveryTestTiming {
    var repetitions = 3
    var settleSeconds = 2.0
    var pausedSeekHoldSeconds = 2.0
    var rapidPausedHoldSeconds = 1.0
    var continuousSeekSpacing = 0.15
    var recoveryTimeout = 10.0
    var preparationTimeout = 20.0
    var pollSeconds = 0.1
    var now: @MainActor () -> Double = { ProcessInfo.processInfo.systemUptime }
    var sleep: @MainActor (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
}

nonisolated protocol PlaybackRecoveryTestReportPersistence: Sendable {
    func read() async throws -> PlaybackRecoveryTestReport?
    func write(_ report: PlaybackRecoveryTestReport, revision: UInt64) async throws
}

actor PlaybackRecoveryTestReportDisk: PlaybackRecoveryTestReportPersistence {
    private let url: URL
    private var newestRevision: UInt64 = 0
    init(url: URL = URL.applicationSupportDirectory
            .appending(path: "PlaybackRecoveryTests", directoryHint: .isDirectory).appending(path: "latest.json")
    ) { self.url = url }
    func read() throws -> PlaybackRecoveryTestReport? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        guard data.count <= 1_048_576 else { throw CocoaError(.fileReadTooLarge) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(PlaybackRecoveryTestReport.self, from: data)
    }
    func write(_ report: PlaybackRecoveryTestReport, revision: UInt64) throws {
        guard revision >= newestRevision else { return }
        newestRevision = revision
        let data = Data(report.exportText.utf8)
        guard !data.isEmpty, data.count <= 1_048_576 else { throw CocoaError(.fileWriteUnknown) }
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var directoryURL = directory
        try directoryURL.setResourceValues(values)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

@MainActor final class PlaybackRecoveryTestReportStore: ObservableObject {
    static let shared = PlaybackRecoveryTestReportStore()
    @Published private(set) var report: PlaybackRecoveryTestReport?
    @Published private(set) var persistenceError: String?
    private let disk: any PlaybackRecoveryTestReportPersistence
    private var revision: UInt64 = 0
    private var pendingWrite: Task<Void, Never>?
    init(disk: any PlaybackRecoveryTestReportPersistence = PlaybackRecoveryTestReportDisk()) {
        self.disk = disk
        Task { @MainActor [weak self, disk] in
            do {
                guard var loaded = try await disk.read(), let self, self.revision == 0 else { return }
                if loaded.status == "running" {
                    loaded.status = "interrupted"
                    loaded.reason = "上次测试未正常结束"
                    loaded.endedAt = Date()
                    if loaded.trials.last?.outcome == "running" {
                        loaded.trials[loaded.trials.count - 1].outcome = "interrupted"
                        loaded.trials[loaded.trials.count - 1].reason = loaded.reason
                    }
                    self.report = loaded
                    self.persist(loaded)
                } else { self.report = loaded }
            } catch {
                guard let self, self.revision == 0 else { return }
                self.persistenceError = "上次报告读取失败；新测试仍可开始。"
            }
        }
    }
    func begin(_ report: PlaybackRecoveryTestReport) {
        self.report = report
        persistenceError = nil
        persist(report)
    }
    func update(_ report: PlaybackRecoveryTestReport) {
        guard self.report?.runID == report.runID else { return }
        self.report = report
        persist(report)
    }
    func flush() async { await pendingWrite?.value }
    private func persist(_ report: PlaybackRecoveryTestReport) {
        revision &+= 1
        let requestedRevision = revision
        pendingWrite = Task { @MainActor [weak self, disk] in
            do {
                try await disk.write(report, revision: requestedRevision)
                if let self, self.revision == requestedRevision { self.persistenceError = nil }
            } catch {
                if let self, self.revision == requestedRevision { self.persistenceError = "报告暂未保存，请立即复制当前报告。" }
            }
        }
    }
}

@MainActor final class PlaybackRecoveryTestRunner: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var progressText = "尚未开始"
    @Published private(set) var secondsRemaining = 0
    @Published private(set) var report: PlaybackRecoveryTestReport?
    private let driver: any PlaybackRecoveryTestDriving
    private let timing: PlaybackRecoveryTestTiming
    private let reports: PlaybackRecoveryTestReportStore
    private var task: Task<Void, Never>?
    private var generation = 0
    private var trialStartedAt: Double?
    private var sourceIdentity = ""
    private var networkClass = ""
    init(driver: any PlaybackRecoveryTestDriving, timing: PlaybackRecoveryTestTiming = PlaybackRecoveryTestTiming(),
        reports: PlaybackRecoveryTestReportStore = .shared) {
        self.driver = driver
        self.timing = timing
        self.reports = reports
    }
    var readinessMessage: String? {
        let value = driver.observation
        if let issue = value.issue { return issue }
        guard value.available else { return "请先让视频开始播放，再打开测试页。" }
        guard value.duration.isFinite, value.duration >= 300 else { return "请选择至少5分钟的普通视频。" }
        return nil
    }
    func start(onlyPauseBoundary: Bool = false, onlySeek: Bool = false) {
        guard !isRunning, readinessMessage == nil else { return }
        generation &+= 1
        let token = generation
        let snapshot = driver.observation
        sourceIdentity = snapshot.sourceIdentity
        networkClass = snapshot.networkClass
        let (scenarios, testPlanName, repetitions): ([PlaybackRecoveryTestScenario], String, Int) = if onlySeek {
                ([.nearbySeek, .distantSeek, .pausedSeek, .continuousSeek], "seekOnly", 1)
            } else if onlyPauseBoundary {
                ([.deactivatedImmediatePause], "pauseBoundary", timing.repetitions)
            } else { (PlaybackRecoveryTestScenario.allCases, "full", timing.repetitions) }
        var context = driver.reportContext
        context["testPlan"] = testPlanName
        report = PlaybackRecoveryTestReport(context: context, plannedTrialCount: scenarios.count * repetitions)
        guard let report else { return }
        reports.begin(report)
        isRunning = true
        progressText = "准备测试"
        driver.onMetric = { [weak self] kind, message in
            if let self, self.generation == token { self.record(kind: kind, message: message) }
        }
        driver.onInterrupt = { [weak self] reason in
            if let self, self.generation == token { self.cancel(reason: reason) }
        }
        driver.setTestingActive(true)
        task = Task { @MainActor [weak self] in
            await self?.execute(scenarios: scenarios, repetitions: repetitions, generation: token)
        }
    }
    func cancel(reason: String = "用户停止", pausePlayback: Bool = true) {
        guard isRunning else { return }
        generation &+= 1
        task?.cancel()
        task = nil
        finish(status: "interrupted", reason: reason, pausePlayback: pausePlayback)
    }
    private func execute(scenarios: [PlaybackRecoveryTestScenario], repetitions: Int, generation token: Int) async {
        do {
            for scenario in scenarios {
                for repetition in 1...repetitions {
                    try check(token)
                    progressText = "\(scenario.title) · 第\(repetition)/\(repetitions)次 · 准备"
                    trialStartedAt = nil
                    try await prepare(scenario: scenario, token: token)
                    try check(token)
                    report?.trials.append(
                        PlaybackRecoveryTestTrial(id: UUID(), scenario: scenario, repetition: repetition))
                    trialStartedAt = timing.now()
                    checkpoint()
                    progressText = "\(scenario.title) · 第\(repetition)/\(repetitions)次"
                    if let pause = scenario.pauseSeconds {
                        try await pauseTrial(seconds: pause, token: token)
                    } else if scenario == .deactivatedImmediatePause {
                        try await deactivatedImmediatePauseTrial(token: token)
                    } else if scenario.isRapidToggle {
                        try await rapidToggleTrial(scenario: scenario, token: token)
                    } else { try await seekTrial(scenario: scenario, repetition: repetition, token: token) }
                    try check(token)
                    trialStartedAt = nil
                    checkpoint()
                }
            }
            finish(status: "completed", reason: nil, pausePlayback: true)
        } catch is CancellationError {
        } catch let error as TestError {
            guard token == generation, isRunning else { return }
            finish(status: error.isInterruption ? "interrupted" : "failed", reason: error.message, pausePlayback: true)
        } catch {
            guard token == generation, isRunning else { return }
            finish(status: "failed", reason: "测试执行异常", pausePlayback: true)
        }
    }
    private func prepare(scenario: PlaybackRecoveryTestScenario, token: Int) async throws {
        driver.play()
        try check(token)
        driver.seek(to: scenario == .nearbySeek ? 0.35 : 0.2)
        let ready = try await wait(seconds: timing.preparationTimeout, token: token) {
            let value = self.driver.observation
            return value.isPlaying && !value.isSeeking && !value.isBuffering
        }
        guard ready else { throw TestError(message: "准备阶段未能恢复播放", isInterruption: false) }
        try await delay(timing.settleSeconds, token: token)
    }
    private func pauseTrial(seconds: Double, token: Int) async throws {
        updateTrial { $0.requestedPauseSeconds = seconds }
        let pausedAt = timing.now()
        driver.pause()
        try check(token)
        let pauseReturnedAt = timing.now()
        updateTrial { $0.pauseCommandMilliseconds = max(0, (pauseReturnedAt - pausedAt) * 1_000) }
        try await delay(seconds, token: token, requiresPaused: true)
        let playRequestedAt = timing.now()
        updateTrial {
            $0.actualPauseMilliseconds = max(0, (playRequestedAt - pausedAt) * 1_000)
            $0.pauseHoldMilliseconds = max(0, (playRequestedAt - pauseReturnedAt) * 1_000)
        }
        driver.play()
        try check(token)
        updateTrial { $0.playCommandMilliseconds = max(0, (timing.now() - playRequestedAt) * 1_000) }
        let found = try await wait(seconds: timing.recoveryTimeout, token: token) {
            self.hasResumeFrame || self.hasFrameObservationTimeout
        }
        if hasResumeFrame {
            completeTrial("observed")
        } else { completeTrial(found ? "missingEvidence" : "timeout", reason: "未采集到本次恢复后的前进视频时间戳；不能记为0毫秒或成功") }
        try await delay(timing.settleSeconds, token: token)
    }
    private func seekTrial(scenario: PlaybackRecoveryTestScenario, repetition: Int, token: Int) async throws {
        let duration = driver.observation.duration
        let targets: [Double] = switch scenario {
            case .nearbySeek: [min(max(
                            (driver.observation.currentTime + (repetition.isMultiple(of: 2) ? -12.0 : 12.0)) / duration,
                            0.1), 0.85)]
            case .distantSeek: [repetition.isMultiple(of: 2) ? 0.8 : 0.7]
            case .pausedSeek: [0.55]
            case .continuousSeek: [0.4, 0.75, 0.3]
            default: []
            }
        updateTrial { $0.targetProgresses = targets }
        if scenario == .pausedSeek {
            let startedAt = timing.now()
            driver.pause()
            try check(token)
            updateTrial { $0.pauseCommandMilliseconds = max(0, (timing.now() - startedAt) * 1_000) }
        }
        for (index, target) in targets.enumerated() {
            try check(token)
            let startedAt = timing.now()
            driver.seek(to: target)
            try check(token)
            updateTrial {
                $0.seekCommandMilliseconds =
                    ($0.seekCommandMilliseconds ?? []) + [max(0, (timing.now() - startedAt) * 1_000)]
            }
            if index < targets.count - 1 { try await delay(timing.continuousSeekSpacing, token: token) }
        }
        guard let target = targets.last else { return }
        let targetSeconds = target * duration
        if scenario == .pausedSeek {
            let completed = try await wait(seconds: timing.recoveryTimeout, token: token) {
                self.hasSeekTransition(targetSeconds: targetSeconds) && !self.driver.observation.isSeeking
            }
            guard completed else {
                completeTrial("timeout", reason: "暂停跳转未取得完成记录")
                return }
            let holdStartedAt = timing.now()
            try await delay(timing.pausedSeekHoldSeconds, token: token, requiresPaused: true)
            updateTrial {
                $0.pauseHoldMilliseconds = max(0, (timing.now() - holdStartedAt) * 1_000)
                $0.checks["keptPaused"] = true
            }
            let baseline = driver.observation.currentTime
            let playStartedAt = timing.now()
            driver.play()
            try check(token)
            updateTrial { $0.playCommandMilliseconds = max(0, (timing.now() - playStartedAt) * 1_000) }
            let resumed = try await wait(seconds: timing.recoveryTimeout, token: token) {
                let value = self.driver.observation
                return value.isPlaying && !value.isSeeking && value.currentTime > baseline + 0.2
            }
            updateTrial { $0.checks["progressAdvancedAfterPlayCommand"] = resumed }
            completeTrial(resumed ? "observed" : "missingEvidence", reason: resumed ? nil : "恢复后未观察到播放进度前进")
        } else {
            let recovered = try await wait(seconds: timing.recoveryTimeout, token: token) {
                self.hasSeekRecovery(targetSeconds: targetSeconds) && !self.driver.observation.isSeeking
            }
            completeTrial(recovered ? "observed" : "timeout", reason: recovered ? nil : "最后目标未在采样窗口取得恢复记录")
        }
        try await delay(timing.settleSeconds, token: token)
    }
    private var metrics: [PlaybackRecoveryTestMetric] { report?.trials.last?.metrics ?? [] }
    private func rapidToggleTrial(scenario: PlaybackRecoveryTestScenario, token: Int) async throws {
        let actions: [String] = switch scenario {
            case .immediateResume: ["pause", "play"]
            case .rapidTogglePlaying: ["pause", "play", "pause", "play"]
            default: ["pause", "play", "pause", "play", "pause"]
            }
        var finalPlayMetricIndex = 0
        var playedDuringDeactivation = false
        for (index, action) in actions.enumerated() {
            if index > 0, scenario != .immediateResume { try await delay(0.02, token: token) }
            if action == "play" { finalPlayMetricIndex = metrics.count }
            let command = try issueCommand(action, token: token)
            if action == "play" {
                playedDuringDeactivation = playedDuringDeactivation || command.audioDeactivationPending == true
            }
        }
        updateTrial { $0.checks["playedDuringDeactivation"] = playedDuringDeactivation }
        if scenario == .rapidTogglePaused {
            let idle = try await wait(seconds: timing.recoveryTimeout, token: token) {
                let value = self.driver.observation
                return value.audioDeactivationPending == false || value.isPlaying || value.wantsPlayback
            }
            try await delay(timing.rapidPausedHoldSeconds, token: token, requiresPaused: true)
            updateTrial { $0.checks["keptPaused"] = true }
            completeTrial(idle && playedDuringDeactivation ? "observed" : "missingEvidence",
                reason: idle && playedDuringDeactivation ? nil : "未取得音频停用在途及最终停止等待的证据")
        } else {
            let resumed = try await wait(seconds: timing.recoveryTimeout, token: token) {
                let value = self.driver.observation
                return self.hasResumeFrame(since: finalPlayMetricIndex) && value.isPlaying && value.wantsPlayback
                    && !value.isSeeking
            }
            updateTrial { $0.checks["finalPlayRecovered"] = resumed }
            completeTrial(resumed && playedDuringDeactivation ? "observed" : resumed ? "missingEvidence" : "timeout",
                reason: resumed && playedDuringDeactivation ? nil : "未取得停用在途或最后播放命令的恢复证据")
        }
        try await delay(timing.settleSeconds, token: token)
    }
    private func issueCommand(_ action: String, token: Int) throws -> PlaybackRecoveryTestCommand {
        try check(token)
        let startedAt = timing.now()
        let pending = driver.observation.audioDeactivationPending
        if action == "play" { driver.play() } else { driver.pause() }
        try check(token)
        let after = driver.observation
        let command = PlaybackRecoveryTestCommand(
            action: action, startedMilliseconds: max(0, (startedAt - (trialStartedAt ?? startedAt)) * 1_000),
            durationMilliseconds: max(0, (timing.now() - startedAt) * 1_000), audioDeactivationPending: pending,
            isPlayingAfterCommand: after.isPlaying, wantsPlaybackAfterCommand: after.wantsPlayback)
        updateTrial { $0.commands = ($0.commands ?? []) + [command] }
        return command
    }
    private func deactivatedImmediatePauseTrial(token: Int) async throws {
        _ = try issueCommand("pause", token: token)
        let idle = try await wait(seconds: timing.recoveryTimeout, token: token) {
            let value = self.driver.observation
            return value.audioDeactivationPending == false || value.isPlaying || value.wantsPlayback
        }
        try await delay(0, token: token, requiresPaused: true)
        guard idle, driver.observation.audioDeactivationPending == false else {
            completeTrial("missingEvidence", reason: "未确认音频停用结束，没有执行边界播放／暂停")
            return }
        let play = try issueCommand("play", token: token)
        let pause = try issueCommand("pause", token: token)
        let covered = play.audioDeactivationPending == false && pause.audioDeactivationPending == false
            && play.isPlayingAfterCommand == true && play.wantsPlaybackAfterCommand == true
        updateTrial {
            $0.checks["deactivationFinishedBeforePlay"] = play.audioDeactivationPending == false
            $0.checks["deactivationFinishedBeforeFinalPause"] = pause.audioDeactivationPending == false
            $0.checks["playingBeforeFinalPause"] = play.isPlayingAfterCommand == true
            $0.checks["playIntentBeforeFinalPause"] = play.wantsPlaybackAfterCommand == true
        }
        let finished = try await wait(seconds: timing.recoveryTimeout, token: token) {
            let value = self.driver.observation
            return value.audioDeactivationPending == false || value.isPlaying || value.wantsPlayback
        }
        try await delay(timing.rapidPausedHoldSeconds, token: token, requiresPaused: true)
        updateTrial { $0.checks["keptPaused"] = true }
        completeTrial(finished && covered ? "observed" : "missingEvidence",
            reason: finished && covered ? nil : "未取得停用已结束、实际播放及最后暂停保持的完整边界证据")
        try await delay(timing.settleSeconds, token: token)
    }
    private var hasResumeFrame: Bool { hasResumeFrame(since: 0) }
    private func hasResumeFrame(since index: Int) -> Bool {
        let currentMetrics = metrics.dropFirst(index)
        let ids = Set(currentMetrics.filter { $0.kind == "manualResume" && $0.fields["stage"] == "playRequested" }
                .compactMap { $0.fields["sampleID"] })
        return currentMetrics.contains {
            $0.kind == "manualResume" && $0.fields["stage"] == "firstAdvancingFrame" && $0.fields["playToFrame"] != nil
                && $0.fields["playToFrame"] != "-" && $0.fields["sampleID"].map(ids.contains) == true
        }
    }
    private var hasFrameObservationTimeout: Bool {
        metrics.contains { $0.kind == "manualResume" && $0.fields["stage"] == "frameObservationTimeout" }
    }
    private func hasSeekTransition(targetSeconds: Double) -> Bool {
        metrics.contains { $0.kind == "seek" && matchesTarget($0, targetSeconds) }
    }
    private func hasSeekRecovery(targetSeconds: Double) -> Bool {
        let ids = Set(
            metrics.filter { $0.kind == "seek" && matchesTarget($0, targetSeconds) }.compactMap { $0.fields["sampleID"] }
        )
        return metrics.contains {
            $0.kind == "seekRecovery" && $0.fields["recovered"] == "true" && $0.fields["mode"] == "seekPlaying"
                && $0.fields["total"] != nil && $0.fields["total"] != "-"
                && $0.fields["sampleID"].map(ids.contains) == true
        }
    }
    private func matchesTarget(_ metric: PlaybackRecoveryTestMetric, _ seconds: Double) -> Bool {
        guard let raw = metric.fields["requestedTargetSeconds"], let target = Double(raw), target.isFinite else {
            return false
        }
        return abs(target - seconds) <= 0.01
    }
    private func record(kind: String, message: String) {
        guard isRunning, let start = trialStartedAt, let metric = PlaybackRecoveryTestMetric.parse(
                kind: kind, message: message, receivedMilliseconds: max(0, (timing.now() - start) * 1_000))
        else { return }
        updateTrial {
            if $0.metrics.count < 32 { $0.metrics.append(metric) } else { $0.checks["metricsTruncated"] = true }
        }
        checkpoint()
        if kind == "failure" { cancel(reason: "播放器报告播放失败") }
    }
    private func delay(_ seconds: Double, token: Int, requiresPaused: Bool = false) async throws {
        let deadline = timing.now() + seconds
        while timing.now() < deadline {
            try check(token)
            try verifyPausedIfNeeded(requiresPaused)
            let remaining = max(0, deadline - timing.now())
            let displayed = Int(ceil(remaining))
            if secondsRemaining != displayed { secondsRemaining = displayed }
            try await timing.sleep(min(timing.pollSeconds, remaining))
        }
        try check(token)
        try verifyPausedIfNeeded(requiresPaused)
        secondsRemaining = 0
    }
    private func verifyPausedIfNeeded(_ requiresPaused: Bool) throws {
        guard requiresPaused else { return }
        let value = driver.observation
        guard value.isPlaying || value.wantsPlayback else { return }
        updateTrial {
            $0.checks["keptPaused"] = false
            $0.checks["playingAtPauseFailure"] = value.isPlaying
            $0.checks["wantsPlaybackAtPauseFailure"] = value.wantsPlayback
            $0.checks["audioDeactivationPendingAtPauseFailure"] = value.audioDeactivationPending
        }
        throw TestError(message: "暂停期间出现播放意图或播放状态", isInterruption: false)
    }
    private func wait(seconds: Double, token: Int, predicate: () -> Bool) async throws -> Bool {
        let deadline = timing.now() + seconds
        while true {
            try check(token)
            if predicate() { return true }
            guard timing.now() < deadline else { return false }
            try await timing.sleep(min(timing.pollSeconds, max(0, deadline - timing.now())))
        }
    }
    private func check(_ token: Int) throws {
        try Task.checkCancellation()
        guard token == generation, isRunning else { throw CancellationError() }
        let value = driver.observation
        if let issue = value.issue { throw TestError(message: issue, isInterruption: true) }
        guard value.sourceIdentity == sourceIdentity else {
            throw TestError(message: "视频源或倍速发生变化", isInterruption: true)
        }
        guard value.networkClass == networkClass else {
            throw TestError(message: "网络类型发生变化，请在稳定网络重新开始", isInterruption: true)
        }
    }
    private func updateTrial(_ update: (inout PlaybackRecoveryTestTrial) -> Void) {
        guard var current = report, !current.trials.isEmpty else { return }
        update(&current.trials[current.trials.count - 1])
        report = current
    }
    private func completeTrial(_ outcome: String, reason: String? = nil) {
        updateTrial {
            $0.outcome = outcome
            $0.reason = reason
        }
    }
    private func checkpoint() {
        if let report { reports.update(report) }
    }
    private func finish(status: String, reason: String?, pausePlayback: Bool) {
        guard isRunning else { return }
        isRunning = false
        secondsRemaining = 0
        trialStartedAt = nil
        if report?.trials.last?.outcome == "running" { completeTrial(status, reason: reason) }
        report?.status = status
        report?.reason = reason
        report?.endedAt = Date()
        progressText = status == "completed" ? "测试结束" : "测试已停止"
        driver.onMetric = nil
        driver.onInterrupt = nil
        if pausePlayback, driver.observation.issue == nil, driver.observation.sourceIdentity == sourceIdentity {
            driver.pause()
        }
        driver.setTestingActive(false)
        checkpoint()
        task = nil
    }
    private struct TestError: Error {
        let message: String
        let isInterruption: Bool
    }
}

enum PlaybackRecoveryTestSettings {
    static let showsPlayerMenuEntryKey = "cc.bili.playback.showsRecoveryTestEntry.v1"
}

struct PlaybackRecoveryTestView: View {
    @ObservedObject private var player: PlayerStateViewModel
    @ObservedObject private var runner: PlaybackRecoveryTestRunner
    @StateObject private var reports = PlaybackRecoveryTestReportStore.shared
    init(player: PlayerStateViewModel) {
        self.player = player
        runner = player.recoveryTestRunner
    }
    var body: some View {
        List {
            Section {
                Text("自动执行暂停、恢复、进度跳转和快速暂停／播放，共33次，约12分钟。请保持App前台；测试期间会保持屏幕常亮，并改变当前播放进度。结束后暂停播放。")
                Text("暂停边界短测只执行新增情景3次，通常约1分钟，准备或停用超时会延长。可随时停止；新测试会替换上一轮报告。").foregroundStyle(.secondary)
            }
            Section {
                if runner.isRunning {
                    Text(runner.progressText).accessibilityIdentifier("recovery.test.progress")
                    if runner.secondsRemaining > 0 { Text("剩余约\(runner.secondsRemaining)秒").monospacedDigit() }
                    Button("停止测试", role: .destructive) { runner.cancel() }.accessibilityIdentifier("recovery.test.stop")
                } else {
                    if let message = runner.readinessMessage { Text(message).foregroundStyle(.secondary) }
                    Button("快进跳转短测（4项）") { runner.start(onlySeek: true) }.disabled(runner.readinessMessage != nil)
                        .accessibilityIdentifier("recovery.test.startSeek")
                    Button("暂停边界短测（3次）") { runner.start(onlyPauseBoundary: true) }
                        .disabled(runner.readinessMessage != nil).accessibilityIdentifier("recovery.test.startBoundary")
                    Button(runner.report == nil ? "开始自动测试" : "重新开始自动测试") { runner.start() }
                        .disabled(runner.readinessMessage != nil).accessibilityIdentifier("recovery.test.start")
                }
            }
            if !runner.isRunning, let report = runner.report {
                PlaybackRecoveryTestReportSection(report: report, persistenceError: reports.persistenceError)
            }
        }.navigationTitle("自动恢复测试").navigationBarTitleDisplayMode(.inline)
            .onDisappear { runner.cancel(reason: "离开自动测试页") }
    }
}

struct PlaybackRecoveryTestSavedReportView: View {
    @StateObject private var store = PlaybackRecoveryTestReportStore.shared
    var body: some View {
        List {
            if let report = store.report {
                PlaybackRecoveryTestReportSection(report: report, persistenceError: store.persistenceError)
            } else {
                Text(store.persistenceError ?? "暂无报告。请先在“开发者与诊断”打开自动恢复测试入口，再从视频的“更多播放设置”进入测试。")
                    .foregroundStyle(.secondary)
            }
        }.navigationTitle("自动恢复测试报告").navigationBarTitleDisplayMode(.inline)
    }
}

private struct PlaybackRecoveryTestReportSection: View {
    let report: PlaybackRecoveryTestReport
    let persistenceError: String?
    @State private var didCopy = false
    var body: some View {
        Section("测试报告") {
            Text(statusText).accessibilityIdentifier("recovery.test.result")
            Text("已采集 \(observedCount)/\(report.plannedTrialCount) 项；其余项目请以报告中的超时、中断或缺失数据标记为准。")
            if let reason = report.reason { Text(reason).foregroundStyle(.secondary) }
            if let persistenceError { Text(persistenceError).foregroundStyle(.orange) }
            Button {
                UIPasteboard.general.string = report.exportText
                didCopy = true
            } label: {
                Label(didCopy ? "已复制测试报告" : "复制测试报告", systemImage: didCopy ? "checkmark" : "doc.on.doc")
            }.accessibilityIdentifier("recovery.test.copy")
            ShareLink(item: report.exportText) { Label("分享测试报告", systemImage: "square.and.arrow.up") }
            Text("自动测试记录恢复数据，不代替画面、声音或触摸手势的人工验收。").font(.footnote).foregroundStyle(.secondary)
        }
    }
    private var observedCount: Int { report.trials.filter { $0.outcome == "observed" }.count }
    private var statusText: String {
        switch report.status {
        case "completed": "测试结束"
        case "running": "测试正在进行，当前为部分数据"
        case "failed": "测试遇到异常，已保留部分数据"
        default: "测试已中断，已保留部分数据"
        }
    }
}

@MainActor final class PlayerRecoveryTestDriver: PlaybackRecoveryTestDriving {
    private weak var player: PlayerStateViewModel?
    private let metricsID: String
    private let setRecoveryIdleTimerReason: @MainActor (Bool) -> Void
    private let readIdleTimerDisabled: @MainActor () -> Bool
    private let restoreExternalIdleTimerDisabled: @MainActor (Bool) -> Void
    private let hasManagedIdleTimerReason: @MainActor () -> Bool
    private var cancellables = Set<AnyCancellable>()
    private var interruptionCancellables = Set<AnyCancellable>()
    private var isTestingActive = false
    private var shouldRestoreExternalIdleTimerEnabled = false
    var onMetric: (@MainActor (String, String) -> Void)?
    var onInterrupt: (@MainActor (String) -> Void)?
    init(
        player: PlayerStateViewModel,
        metricsID: String,
        setRecoveryIdleTimerReason: @escaping @MainActor (Bool) -> Void = {
            AppIdleTimerCoordinator.shared.setReason(AppIdleTimerCoordinator.recoveryDiagnosticsReason, active: $0)
        },
        readIdleTimerDisabled: @escaping @MainActor () -> Bool = { UIApplication.shared.isIdleTimerDisabled },
        restoreExternalIdleTimerDisabled: @escaping @MainActor (Bool) -> Void = {
            UIApplication.shared.isIdleTimerDisabled = $0
        },
        hasManagedIdleTimerReason: @escaping @MainActor () -> Bool = {
            AppIdleTimerCoordinator.shared.isIdleTimerDisabled
        }
    ) {
        self.player = player
        self.metricsID = metricsID
        self.setRecoveryIdleTimerReason = setRecoveryIdleTimerReason
        self.readIdleTimerDisabled = readIdleTimerDisabled
        self.restoreExternalIdleTimerDisabled = restoreExternalIdleTimerDisabled
        self.hasManagedIdleTimerReason = hasManagedIdleTimerReason
        PlayerPerformanceStore.shared.updates.filter { $0.metricsID == metricsID }.sink { [weak self] _ in
            guard let self, let event = PlayerPerformanceStore.shared.events.last, event.metricsID == metricsID else {
                return }
            let kind: String
            switch event.kind {
            case .manualResumeRecovery: kind = "manualResume"
            case .seek: kind = "seek"
            case .seekRecovery: kind = "seekRecovery"
            case .failed: kind = "failure"
            default: return
            }
            self.onMetric?(kind, event.message ?? "")
        }.store(in: &cancellables)
    }
    var observation: PlaybackRecoveryTestObservation {
        player?.recoveryTestObservation() ?? PlaybackRecoveryTestObservation(issue: "播放器已退出")
    }
    var reportContext: [String: String] {
        guard let player else { return [:] }
        let diagnostics = player.engineDiagnostics
        let session = PlayerPerformanceStore.shared.session(for: metricsID)
        var system = utsname()
        uname(&system)
        let hardware = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return ["appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-",
            "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-",
            "hardwareIdentifier": hardware, "deviceModel": UIDevice.current.model,
            "systemVersion": UIDevice.current.systemVersion, "metricsID": metricsID, "engine": diagnostics.engineName,
            "pipeline": diagnostics.playbackPipeline.rawValue, "codec": diagnostics.codec ?? "-",
            "resolution": diagnostics.resolution ?? "-", "frameRate": diagnostics.frameRate ?? "-",
            "dynamicRange": diagnostics.dynamicRange.rawValue, "quality": safeText(session?.selectedQualityMessage),
            "startupQuality": session?.startupQuality.map(String.init) ?? "-",
            "durationSeconds": String(observation.duration), "playbackRate": String(player.playbackRate.rawValue),
            "networkClass": observation.networkClass,
            "lowPowerMode": String(ProcessInfo.processInfo.isLowPowerModeEnabled),
            "thermalState": String(ProcessInfo.processInfo.thermalState.rawValue),
            "avPlayerStartupExperiment": session?.avPlayerStartupPathOptimizationExperimentEnabled.map(String.init)
                ?? "-",
            "piliPlusSelectionExperiment": session?.piliPlusStylePlayURLSelectionExperimentEnabled.map(String.init)
                ?? "-", ]
    }
    private func safeText(_ value: String?) -> String {
        guard let value else { return "-" }
        let lowered = value.lowercased()
        guard !lowered.contains("http"), !lowered.contains("cookie"), !lowered.contains("token") else { return "-" }
        return String(value.prefix(256))
    }
    func setTestingActive(_ active: Bool) {
        if active {
            guard !isTestingActive else { return }
            isTestingActive = true
            shouldRestoreExternalIdleTimerEnabled = readIdleTimerDisabled() && !hasManagedIdleTimerReason()
            setRecoveryIdleTimerReason(true)
            NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
                .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.onInterrupt?("App离开前台") }
                .store(in: &interruptionCancellables)
            NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
                .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.onInterrupt?("音频会话受到系统中断") }
                .store(in: &interruptionCancellables)
        } else {
            interruptionCancellables.removeAll()
            guard isTestingActive else { return }
            isTestingActive = false
            let restoreExternal = shouldRestoreExternalIdleTimerEnabled
            shouldRestoreExternalIdleTimerEnabled = false
            setRecoveryIdleTimerReason(false)
            if restoreExternal && !readIdleTimerDisabled() {
                restoreExternalIdleTimerDisabled(true)
            }
        }
    }
    func pause() { player?.pause() }
    func play() { player?.playFromUserInteraction() }
    func seek(to progress: Double) {
        guard let player, !player.isTerminated else { return }
        player.beginUserScrubInteraction(source: .nativeProgress)
        player.seekAfterSliderCommit(to: progress)
    }
}
