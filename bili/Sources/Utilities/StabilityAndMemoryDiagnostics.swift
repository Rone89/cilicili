import Darwin
import Foundation
import UIKit
import os

nonisolated enum StabilityTerminationClassification: String, Codable, Equatable, Sendable {
    case probableForegroundOOM
    case probableForegroundWatchdogOrCrash

    var title: String {
        switch self {
        case .probableForegroundOOM:
            return "疑似前台内存 OOM（Jetsam 强杀）"
        case .probableForegroundWatchdogOrCrash:
            return "疑似前台崩溃或主线程卡死强杀"
        }
    }

    var shortTag: String {
        switch self {
        case .probableForegroundOOM: return "OOM"
        case .probableForegroundWatchdogOrCrash: return "Crash/Hang"
        }
    }
}

nonisolated struct StabilityMemorySample: Codable, Equatable, Sendable {
    let timestamp: Date
    let uptimeSeconds: Int
    let footprintMB: Double
    let availableMB: Double
    let thermalState: String
    let lowPowerMode: Bool
    let displayMode: String
    let activeRoute: String
}

nonisolated struct StabilityBreadcrumb: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let timestamp: Date
    let uptimeSeconds: Int
    let category: String
    let message: String

    init(
        id: String = UUID().uuidString,
        timestamp: Date = Date(),
        uptimeSeconds: Int,
        category: String,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.uptimeSeconds = uptimeSeconds
        self.category = category
        self.message = message
    }
}

nonisolated struct StabilitySessionState: Codable, Equatable, Sendable {
    let sessionID: String
    let appVersion: String
    let buildNumber: String
    let osVersion: String
    let deviceModel: String
    let startedAt: Date
    var lastHeartbeatAt: Date
    var uptimeSeconds: Int
    var appState: String
    var isCleanExit: Bool
    var peakFootprintMB: Double
    var minAvailableMB: Double
    var memoryWarningCount: Int
    var lastDisplayMode: String
    var lastActiveRoute: String
    var latestMemory: StabilityMemorySample
    var recentMemoryTrend: [StabilityMemorySample]
    var breadcrumbs: [StabilityBreadcrumb]
}

nonisolated struct StabilityTerminationReport: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let detectedAt: Date
    let classification: StabilityTerminationClassification
    let appVersion: String
    let buildNumber: String
    let osVersion: String
    let deviceModel: String
    let sessionStartedAt: Date
    let lastHeartbeatAt: Date
    let uptimeSeconds: Int
    let peakFootprintMB: Double
    let lastFootprintMB: Double
    let minAvailableMB: Double
    let lastAvailableMB: Double
    let memoryWarningCount: Int
    let lastThermalState: String
    let lastDisplayMode: String
    let lastActiveRoute: String
    let memoryTrend: [StabilityMemorySample]
    let breadcrumbs: [StabilityBreadcrumb]
}

nonisolated struct StabilityLiveSnapshot: Equatable, Sendable {
    let isMonitoringEnabled: Bool
    let appVersion: String
    let buildNumber: String
    let osVersion: String
    let deviceModel: String
    let startedAt: Date
    let uptimeSeconds: Int
    let currentFootprintMB: Double
    let peakFootprintMB: Double
    let currentAvailableMB: Double
    let minAvailableMB: Double
    let memoryWarningCount: Int
    let thermalState: String
    let lowPowerMode: Bool
    let displayMode: String
    let activeRoute: String
    let recentMemoryTrend: [StabilityMemorySample]
    let breadcrumbs: [StabilityBreadcrumb]
    let history: [StabilityTerminationReport]
}

nonisolated enum StabilityTerminationClassifier {
    static let lowAvailableMemoryThresholdMB: Double = 180
    static let highFootprintThresholdMB: Double = 900

    static func classify(
        previous: StabilitySessionState,
        currentAppVersion: String,
        currentBuildNumber: String
    ) -> StabilityTerminationClassification? {
        if previous.isCleanExit { return nil }
        if previous.appState != "foreground" { return nil }
        if previous.appVersion != currentAppVersion || previous.buildNumber != currentBuildNumber {
            return nil
        }
        let hasLowAvailable = previous.minAvailableMB > 0 && previous.minAvailableMB < lowAvailableMemoryThresholdMB
        if previous.memoryWarningCount > 0 || hasLowAvailable || previous.peakFootprintMB >= highFootprintThresholdMB {
            return .probableForegroundOOM
        }
        return .probableForegroundWatchdogOrCrash
    }

    static func makeReport(
        from previous: StabilitySessionState,
        classification: StabilityTerminationClassification,
        detectedAt: Date = Date()
    ) -> StabilityTerminationReport {
        StabilityTerminationReport(
            id: previous.sessionID,
            detectedAt: detectedAt,
            classification: classification,
            appVersion: previous.appVersion,
            buildNumber: previous.buildNumber,
            osVersion: previous.osVersion,
            deviceModel: previous.deviceModel,
            sessionStartedAt: previous.startedAt,
            lastHeartbeatAt: previous.lastHeartbeatAt,
            uptimeSeconds: previous.uptimeSeconds,
            peakFootprintMB: previous.peakFootprintMB,
            lastFootprintMB: previous.latestMemory.footprintMB,
            minAvailableMB: previous.minAvailableMB,
            lastAvailableMB: previous.latestMemory.availableMB,
            memoryWarningCount: previous.memoryWarningCount,
            lastThermalState: previous.latestMemory.thermalState,
            lastDisplayMode: previous.lastDisplayMode,
            lastActiveRoute: previous.lastActiveRoute,
            memoryTrend: previous.recentMemoryTrend,
            breadcrumbs: previous.breadcrumbs)
    }
}

nonisolated enum StabilityProcessMemoryReader {
    static func currentFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        if result == KERN_SUCCESS, info.phys_footprint > 0 {
            return Double(info.phys_footprint) / 1_048_576.0
        }
        return 0
    }

    static func availableMemoryMB() -> Double {
        let bytes = os_proc_available_memory()
        guard bytes > 0 else { return 0 }
        return Double(bytes) / 1_048_576.0
    }

    static func hardwareMachineIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let bytes = withUnsafeBytes(of: &systemInfo.machine) { raw in
            raw.prefix { $0 != 0 }
        }
        let raw = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "Unknown" : raw
    }

    static func thermalStateLabel(_ state: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState) -> String {
        switch state {
        case .nominal: return "正常"
        case .fair: return "温热"
        case .serious: return "严重发热"
        case .critical: return "极端过热"
        @unknown default: return "未知"
        }
    }
}

nonisolated enum StabilityDiagnosticsReportFormatter {
    private static func makeISOFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }

    private static func formatUptime(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let mins = clamped / 60
        let secs = clamped % 60
        if mins >= 60 {
            let hours = mins / 60
            let remMins = mins % 60
            return String(format: "%dh%02dm%02ds", hours, remMins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }

    private static func formatMB(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "-" }
        return String(format: "%.1f MB", value)
    }

    static func formattedTextReport(snapshot: StabilityLiveSnapshot) -> String {
        let iso = makeISOFormatter()
        var lines: [String] = [
            "cilicili 闪退与内存水位诊断报告",
            "后台静默监控: \(snapshot.isMonitoringEnabled ? "已开启" : "已关闭")",
            "版本: v\(snapshot.appVersion) (\(snapshot.buildNumber))",
            "设备: \(snapshot.deviceModel) · iOS \(snapshot.osVersion)",
            "屏幕形态: \(snapshot.displayMode)",
            "当前页面: \(snapshot.activeRoute)",
            "导出时间: \(iso.string(from: Date()))",
            "",
            "[当前会话实时状态]",
            "- 已运行: \(formatUptime(snapshot.uptimeSeconds))",
            "- 当前物理内存 (phys_footprint): \(formatMB(snapshot.currentFootprintMB))",
            "- 本轮峰值内存: \(formatMB(snapshot.peakFootprintMB))",
            "- 系统剩余可用内存: \(formatMB(snapshot.currentAvailableMB)) (本轮最低 \(formatMB(snapshot.minAvailableMB)))",
            "- 内存告警次数: \(snapshot.memoryWarningCount)",
            "- 发热 / 低电量: \(snapshot.thermalState) / \(snapshot.lowPowerMode ? "低电量" : "正常")",
        ]

        if !snapshot.recentMemoryTrend.isEmpty {
            lines.append("")
            lines.append("[当前会话内存趋势（最近 \(snapshot.recentMemoryTrend.count) 次采样）]")
            for point in snapshot.recentMemoryTrend.suffix(18) {
                lines.append(
                    "- +\(formatUptime(point.uptimeSeconds)) 占用=\(formatMB(point.footprintMB)) 剩余=\(formatMB(point.availableMB)) [\(point.displayMode)] \(point.activeRoute)"
                )
            }
        }

        if !snapshot.breadcrumbs.isEmpty {
            lines.append("")
            lines.append("[当前会话最近操作轨迹（最近 \(snapshot.breadcrumbs.count) 条）]")
            for crumb in snapshot.breadcrumbs.suffix(15) {
                lines.append("- +\(formatUptime(crumb.uptimeSeconds)) [\(crumb.category)] \(crumb.message)")
            }
        }

        lines.append("")
        lines.append("[历史前台异常退出记录（共 \(snapshot.history.count) 次）]")
        if snapshot.history.isEmpty {
            lines.append("- 暂无异常退出记录（仅在前台活跃态意外中止时归档；正常退后台与版本更新不计入）")
        } else {
            for (index, item) in snapshot.history.prefix(8).enumerated() {
                lines.append("")
                lines.append(
                    "\(index + 1). [\(item.classification.shortTag)] \(item.classification.title) · v\(item.appVersion) (\(item.buildNumber))"
                )
                lines.append(
                    "   存活=\(formatUptime(item.uptimeSeconds)) 最后心跳=\(iso.string(from: item.lastHeartbeatAt)) 设备=\(item.deviceModel) iOS \(item.osVersion)"
                )
                lines.append(
                    "   峰值内存=\(formatMB(item.peakFootprintMB)) 末次内存=\(formatMB(item.lastFootprintMB)) 最低剩余=\(formatMB(item.minAvailableMB)) 内存告警=\(item.memoryWarningCount) 发热=\(item.lastThermalState)"
                )
                lines.append("   末次形态=\(item.lastDisplayMode) · 末次页面=\(item.lastActiveRoute)")
                if !item.memoryTrend.isEmpty {
                    let trendSummary = item.memoryTrend.suffix(10).map {
                        "+\(formatUptime($0.uptimeSeconds)):\(Int($0.footprintMB.rounded()))M(剩\(Int($0.availableMB.rounded()))M)"
                    }.joined(separator: " → ")
                    lines.append("   闪退前趋势: \(trendSummary)")
                }
                if !item.breadcrumbs.isEmpty {
                    lines.append("   闪退前轨迹:")
                    for crumb in item.breadcrumbs.suffix(10) {
                        lines.append("     · +\(formatUptime(crumb.uptimeSeconds)) [\(crumb.category)] \(crumb.message)")
                    }
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    static func exportPayloadData(snapshot: StabilityLiveSnapshot) -> Data {
        let text = formattedTextReport(snapshot: snapshot)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let jsonString: String
        if let encoded = try? encoder.encode(snapshot.history), let decoded = String(data: encoded, encoding: .utf8) {
            jsonString = decoded
        } else {
            jsonString = "[]"
        }
        let combined = """
            \(text)

            ==================== RAW HISTORY JSON ====================
            \(jsonString)
            """
        return Data(combined.utf8)
    }

    static func exportFilename(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "cilicili-stability-\(formatter.string(from: date)).txt"
    }
}

nonisolated final class StabilityDiagnosticsCoordinator: @unchecked Sendable {
    static let shared = StabilityDiagnosticsCoordinator()

    static let monitoringEnabledDefaultsKey = "cc.bili.diagnostics.stabilityMonitoringEnabled.v1"
    static let heartbeatIntervalSeconds: TimeInterval = 10.0
    static let maxTrendSampleCount = 30
    static let maxBreadcrumbCount = 25
    static let maxHistoryCount = 15

    private struct RuntimeState {
        var isStarted = false
        var isMonitoringEnabled: Bool
        var session: StabilitySessionState
        var history: [StabilityTerminationReport] = []
    }

    private let storageDirectoryURL: URL
    private let activeSessionFileURL: URL
    private let historyFileURL: URL
    private let userDefaults: UserDefaults
    private let ioQueue = DispatchQueue(label: "cc.bili.stability-diagnostics.io", qos: .utility)
    private let stateLock: OSAllocatedUnfairLock<RuntimeState>
    private let timerLock = OSAllocatedUnfairLock<DispatchSourceTimer?>(initialState: nil)
    private let isRunningXCTests: Bool

    init(
        storageDirectoryURL: URL? = nil,
        userDefaults: UserDefaults = .standard,
        appVersion: String? = nil,
        buildNumber: String? = nil,
        osVersion: String? = nil,
        deviceModel: String? = nil,
        isRunningXCTests: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    ) {
        let resolvedDir =
            storageDirectoryURL
            ?? (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory)
                .appendingPathComponent("StabilityDiagnostics", isDirectory: true)
        self.storageDirectoryURL = resolvedDir
        self.activeSessionFileURL = resolvedDir.appendingPathComponent("active-session-v1.json")
        self.historyFileURL = resolvedDir.appendingPathComponent("history-v1.json")
        self.userDefaults = userDefaults
        self.isRunningXCTests = isRunningXCTests

        let initialMonitoringEnabled = userDefaults.bool(forKey: Self.monitoringEnabledDefaultsKey)
        let resolvedVersion =
            appVersion ?? (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "-"
        let resolvedBuild = buildNumber ?? (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "-"
        let resolvedOS = osVersion ?? ProcessInfo.processInfo.operatingSystemVersionString
        let resolvedModel = deviceModel ?? StabilityProcessMemoryReader.hardwareMachineIdentifier()

        let now = Date()
        let initialFootprint = StabilityProcessMemoryReader.currentFootprintMB()
        let initialAvailable = StabilityProcessMemoryReader.availableMemoryMB()
        let initialSample = StabilityMemorySample(
            timestamp: now,
            uptimeSeconds: 0,
            footprintMB: initialFootprint,
            availableMB: initialAvailable,
            thermalState: StabilityProcessMemoryReader.thermalStateLabel(),
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            displayMode: "初始化中",
            activeRoute: "启动")

        let initialSession = StabilitySessionState(
            sessionID: UUID().uuidString,
            appVersion: resolvedVersion,
            buildNumber: resolvedBuild,
            osVersion: resolvedOS,
            deviceModel: resolvedModel,
            startedAt: now,
            lastHeartbeatAt: now,
            uptimeSeconds: 0,
            appState: initialMonitoringEnabled ? "foreground" : "disabled",
            isCleanExit: !initialMonitoringEnabled,
            peakFootprintMB: initialFootprint,
            minAvailableMB: initialAvailable,
            memoryWarningCount: 0,
            lastDisplayMode: "初始化中",
            lastActiveRoute: "启动",
            latestMemory: initialSample,
            recentMemoryTrend: initialMonitoringEnabled ? [initialSample] : [],
            breadcrumbs: initialMonitoringEnabled
                ? [StabilityBreadcrumb(timestamp: now, uptimeSeconds: 0, category: "lifecycle", message: "App 启动")]
                : [])

        self.stateLock = OSAllocatedUnfairLock(
            initialState: RuntimeState(isMonitoringEnabled: initialMonitoringEnabled, session: initialSession))
    }

    var isMonitoringEnabled: Bool {
        stateLock.withLock { $0.isMonitoringEnabled }
    }

    func setMonitoringEnabled(_ enabled: Bool) {
        userDefaults.set(enabled, forKey: Self.monitoringEnabledDefaultsKey)
        let now = Date()
        let footprint = StabilityProcessMemoryReader.currentFootprintMB()
        let available = StabilityProcessMemoryReader.availableMemoryMB()
        let thermal = StabilityProcessMemoryReader.thermalStateLabel()
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

        let transition: (didChange: Bool, activeSessionToPersist: StabilitySessionState?) = stateLock.withLock { state in
            guard state.isMonitoringEnabled != enabled else { return (false, nil) }
            state.isMonitoringEnabled = enabled
            if enabled {
                let sample = StabilityMemorySample(
                    timestamp: now,
                    uptimeSeconds: 0,
                    footprintMB: footprint,
                    availableMB: available,
                    thermalState: thermal,
                    lowPowerMode: lowPower,
                    displayMode: state.session.lastDisplayMode,
                    activeRoute: state.session.lastActiveRoute)
                state.session = StabilitySessionState(
                    sessionID: UUID().uuidString,
                    appVersion: state.session.appVersion,
                    buildNumber: state.session.buildNumber,
                    osVersion: state.session.osVersion,
                    deviceModel: state.session.deviceModel,
                    startedAt: now,
                    lastHeartbeatAt: now,
                    uptimeSeconds: 0,
                    appState: "foreground",
                    isCleanExit: false,
                    peakFootprintMB: footprint,
                    minAvailableMB: available,
                    memoryWarningCount: 0,
                    lastDisplayMode: state.session.lastDisplayMode,
                    lastActiveRoute: state.session.lastActiveRoute,
                    latestMemory: sample,
                    recentMemoryTrend: [sample],
                    breadcrumbs: [
                        StabilityBreadcrumb(
                            timestamp: now, uptimeSeconds: 0, category: "lifecycle", message: "开启后台静默监控")
                    ])
                return (true, state.session)
            } else {
                state.session.appState = "disabled"
                state.session.isCleanExit = true
                state.session.recentMemoryTrend.removeAll()
                state.session.breadcrumbs.removeAll()
                return (true, nil)
            }
        }
        guard transition.didChange else { return }

        if enabled {
            if let snapshot = transition.activeSessionToPersist {
                ioQueue.async { [self] in
                    persistActiveSessionOnIOQueue(snapshot)
                }
            }
            if !isRunningXCTests {
                startHeartbeatTimer()
            }
        } else {
            stopHeartbeatTimer()
            ioQueue.async { [self] in
                removeActiveSessionFileOnIOQueue()
            }
        }
    }

    func start() {
        let startResult: (shouldStart: Bool, monitoringEnabled: Bool) = stateLock.withLock { state in
            guard !state.isStarted else { return (false, state.isMonitoringEnabled) }
            state.isStarted = true
            return (true, state.isMonitoringEnabled)
        }
        guard startResult.shouldStart else { return }

        ioQueue.async { [self] in
            loadPreviousSessionAndArchiveIfNeededOnIOQueue()
            if isMonitoringEnabled {
                persistActiveSessionOnIOQueue(snapshotActiveSession())
            } else {
                removeActiveSessionFileOnIOQueue()
            }
        }
        if startResult.monitoringEnabled && !isRunningXCTests {
            startHeartbeatTimer()
        }
    }

    func handleDidEnterBackground() {
        stopHeartbeatTimer()
        guard isMonitoringEnabled else { return }
        let snapshot = mutateSessionAndSample(
            appState: "background",
            isCleanExit: nil,
            breadcrumbCategory: "lifecycle",
            breadcrumbMessage: "进入后台")
        ioQueue.async { [self] in
            persistActiveSessionOnIOQueue(snapshot)
        }
    }

    func handleWillEnterForeground() {
        guard isMonitoringEnabled else { return }
        let snapshot = mutateSessionAndSample(
            appState: "foreground",
            isCleanExit: false,
            breadcrumbCategory: "lifecycle",
            breadcrumbMessage: "回到前台")
        ioQueue.async { [self] in
            persistActiveSessionOnIOQueue(snapshot)
        }
        if !isRunningXCTests {
            startHeartbeatTimer()
        }
    }

    func handleWillTerminate() {
        stopHeartbeatTimer()
        guard isMonitoringEnabled else { return }
        let snapshot = mutateSessionAndSample(
            appState: "terminatedCleanly",
            isCleanExit: true,
            breadcrumbCategory: "lifecycle",
            breadcrumbMessage: "正常退出")
        ioQueue.sync { [self] in
            persistActiveSessionOnIOQueue(snapshot)
        }
    }

    func handleMemoryWarning() {
        guard isMonitoringEnabled else { return }
        let footprint = StabilityProcessMemoryReader.currentFootprintMB()
        let available = StabilityProcessMemoryReader.availableMemoryMB()
        let snapshot = stateLock.withLock { state -> StabilitySessionState in
            let now = Date()
            let uptime = max(0, Int(now.timeIntervalSince(state.session.startedAt).rounded()))
            state.session.memoryWarningCount += 1
            state.session.lastHeartbeatAt = now
            state.session.uptimeSeconds = uptime
            let sample = StabilityMemorySample(
                timestamp: now,
                uptimeSeconds: uptime,
                footprintMB: footprint,
                availableMB: available,
                thermalState: StabilityProcessMemoryReader.thermalStateLabel(),
                lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                displayMode: state.session.lastDisplayMode,
                activeRoute: state.session.lastActiveRoute)
            applySampleLocked(sample, to: &state.session)
            appendBreadcrumbLocked(
                category: "memory",
                message: String(
                    format: "收到系统内存告警 #%d（占用 %.1f MB / 剩余 %.1f MB）",
                    state.session.memoryWarningCount, footprint, available),
                now: now,
                to: &state.session)
            return state.session
        }
        ioQueue.async { [self] in
            persistActiveSessionOnIOQueue(snapshot)
        }
    }

    func updateDisplayMode(_ displayMode: String) {
        let trimmed = displayMode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let shouldPersist = stateLock.withLock { state -> Bool in
            guard state.session.lastDisplayMode != trimmed else { return false }
            state.session.lastDisplayMode = trimmed
            guard state.isMonitoringEnabled else { return false }
            appendBreadcrumbLocked(category: "display", message: "形态切换 → \(trimmed)", now: Date(), to: &state.session)
            return true
        }
        if shouldPersist {
            let snapshot = snapshotActiveSession()
            ioQueue.async { [self] in persistActiveSessionOnIOQueue(snapshot) }
        }
    }

    func updateActiveRoute(_ route: String) {
        let trimmed = route.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        stateLock.withLock { state in
            guard state.session.lastActiveRoute != trimmed else { return }
            state.session.lastActiveRoute = trimmed
            guard state.isMonitoringEnabled else { return }
            appendBreadcrumbLocked(category: "route", message: "进入 \(trimmed)", now: Date(), to: &state.session)
        }
    }

    func recordBreadcrumb(category: String, message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        stateLock.withLock { state in
            guard state.isMonitoringEnabled else { return }
            appendBreadcrumbLocked(category: category, message: trimmed, now: Date(), to: &state.session)
        }
    }

    func liveSnapshot(samplingNow: Bool = true) -> StabilityLiveSnapshot {
        if samplingNow {
            _ = mutateSessionAndSample(
                appState: nil, isCleanExit: nil, breadcrumbCategory: nil, breadcrumbMessage: nil, appendsToTrend: false)
        }
        return stateLock.withLock { state in
            let s = state.session
            return StabilityLiveSnapshot(
                isMonitoringEnabled: state.isMonitoringEnabled,
                appVersion: s.appVersion,
                buildNumber: s.buildNumber,
                osVersion: s.osVersion,
                deviceModel: s.deviceModel,
                startedAt: s.startedAt,
                uptimeSeconds: s.uptimeSeconds,
                currentFootprintMB: s.latestMemory.footprintMB,
                peakFootprintMB: s.peakFootprintMB,
                currentAvailableMB: s.latestMemory.availableMB,
                minAvailableMB: s.minAvailableMB,
                memoryWarningCount: s.memoryWarningCount,
                thermalState: s.latestMemory.thermalState,
                lowPowerMode: s.latestMemory.lowPowerMode,
                displayMode: s.lastDisplayMode,
                activeRoute: s.lastActiveRoute,
                recentMemoryTrend: s.recentMemoryTrend,
                breadcrumbs: s.breadcrumbs,
                history: state.history)
        }
    }

    func clearHistory() {
        stateLock.withLock { state in
            state.history.removeAll()
        }
        ioQueue.async { [self] in
            persistHistoryOnIOQueue([])
        }
    }

    func exportDiagnosticFileURL() -> URL? {
        let snapshot = liveSnapshot(samplingNow: true)
        let data = StabilityDiagnosticsReportFormatter.exportPayloadData(snapshot: snapshot)
        let tempDir = FileManager.default.temporaryDirectory
        if let existing = try? FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil) {
            for url in existing where url.lastPathComponent.hasPrefix("cilicili-stability-") && url.pathExtension == "txt" {
                try? FileManager.default.removeItem(at: url)
            }
        }
        let fileURL = tempDir.appendingPathComponent(StabilityDiagnosticsReportFormatter.exportFilename())
        do {
            try data.write(to: fileURL, options: .atomic)
            return fileURL
        } catch {
            return nil
        }
    }

    /// Synchronously performs startup archival & persistence for deterministic unit tests.
    func startSynchronouslyForTesting() {
        stateLock.withLock { $0.isStarted = true }
        ioQueue.sync { [self] in
            loadPreviousSessionAndArchiveIfNeededOnIOQueue()
            if isMonitoringEnabled {
                persistActiveSessionOnIOQueue(snapshotActiveSession())
            } else {
                removeActiveSessionFileOnIOQueue()
            }
        }
    }

    func flushIOForTesting() {
        ioQueue.sync {}
    }

    private func startHeartbeatTimer() {
        stopHeartbeatTimer()
        let timer = DispatchSource.makeTimerSource(queue: ioQueue)
        timer.schedule(
            deadline: .now() + Self.heartbeatIntervalSeconds,
            repeating: Self.heartbeatIntervalSeconds,
            leeway: .seconds(1))
        timer.setEventHandler { [weak self] in
            guard let self, self.isMonitoringEnabled else { return }
            let snapshot = self.mutateSessionAndSample(
                appState: nil, isCleanExit: nil, breadcrumbCategory: nil, breadcrumbMessage: nil, appendsToTrend: true)
            self.persistActiveSessionOnIOQueue(snapshot)
        }
        timerLock.withLock { $0 = timer }
        timer.resume()
    }

    private func stopHeartbeatTimer() {
        let old = timerLock.withLock { current -> DispatchSourceTimer? in
            let existing = current
            current = nil
            return existing
        }
        old?.cancel()
    }

    private func snapshotActiveSession() -> StabilitySessionState {
        stateLock.withLock { $0.session }
    }

    @discardableResult
    private func mutateSessionAndSample(
        appState: String?,
        isCleanExit: Bool?,
        breadcrumbCategory: String?,
        breadcrumbMessage: String?,
        appendsToTrend: Bool = true
    ) -> StabilitySessionState {
        let footprint = StabilityProcessMemoryReader.currentFootprintMB()
        let available = StabilityProcessMemoryReader.availableMemoryMB()
        let thermal = StabilityProcessMemoryReader.thermalStateLabel()
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        return stateLock.withLock { state in
            let now = Date()
            let uptime = max(0, Int(now.timeIntervalSince(state.session.startedAt).rounded()))
            if let appState { state.session.appState = appState }
            if let isCleanExit { state.session.isCleanExit = isCleanExit }
            state.session.lastHeartbeatAt = now
            state.session.uptimeSeconds = uptime
            let sample = StabilityMemorySample(
                timestamp: now,
                uptimeSeconds: uptime,
                footprintMB: footprint,
                availableMB: available,
                thermalState: thermal,
                lowPowerMode: lowPower,
                displayMode: state.session.lastDisplayMode,
                activeRoute: state.session.lastActiveRoute)
            applySampleLocked(sample, to: &state.session, appendsToTrend: appendsToTrend)
            if let category = breadcrumbCategory, let message = breadcrumbMessage {
                appendBreadcrumbLocked(category: category, message: message, now: now, to: &state.session)
            }
            return state.session
        }
    }

    private func applySampleLocked(
        _ sample: StabilityMemorySample,
        to session: inout StabilitySessionState,
        appendsToTrend: Bool = true
    ) {
        session.latestMemory = sample
        if sample.footprintMB > session.peakFootprintMB {
            session.peakFootprintMB = sample.footprintMB
        }
        if sample.availableMB > 0 {
            if session.minAvailableMB <= 0 || sample.availableMB < session.minAvailableMB {
                session.minAvailableMB = sample.availableMB
            }
        }
        if appendsToTrend {
            session.recentMemoryTrend.append(sample)
            if session.recentMemoryTrend.count > Self.maxTrendSampleCount {
                session.recentMemoryTrend.removeFirst(session.recentMemoryTrend.count - Self.maxTrendSampleCount)
            }
        }
    }

    private func appendBreadcrumbLocked(
        category: String,
        message: String,
        now: Date,
        to session: inout StabilitySessionState
    ) {
        let uptime = max(0, Int(now.timeIntervalSince(session.startedAt).rounded()))
        session.breadcrumbs.append(
            StabilityBreadcrumb(timestamp: now, uptimeSeconds: uptime, category: category, message: message))
        if session.breadcrumbs.count > Self.maxBreadcrumbCount {
            session.breadcrumbs.removeFirst(session.breadcrumbs.count - Self.maxBreadcrumbCount)
        }
    }

    private func loadPreviousSessionAndArchiveIfNeededOnIOQueue() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var loadedHistory: [StabilityTerminationReport] = []
        if let historyData = try? Data(contentsOf: historyFileURL),
            let decoded = try? decoder.decode([StabilityTerminationReport].self, from: historyData)
        {
            loadedHistory = decoded
        }

        let currentMeta = stateLock.withLock { ($0.session.appVersion, $0.session.buildNumber) }
        var didAppendReport = false
        if let activeData = try? Data(contentsOf: activeSessionFileURL),
            let previous = try? decoder.decode(StabilitySessionState.self, from: activeData),
            let classification = StabilityTerminationClassifier.classify(
                previous: previous,
                currentAppVersion: currentMeta.0,
                currentBuildNumber: currentMeta.1)
        {
            let report = StabilityTerminationClassifier.makeReport(from: previous, classification: classification)
            if !loadedHistory.contains(where: { $0.id == report.id }) {
                loadedHistory.insert(report, at: 0)
                if loadedHistory.count > Self.maxHistoryCount {
                    loadedHistory = Array(loadedHistory.prefix(Self.maxHistoryCount))
                }
                didAppendReport = true
            }
        }

        let finalHistory = loadedHistory
        stateLock.withLock { state in
            state.history = finalHistory
        }
        if didAppendReport {
            persistHistoryOnIOQueue(finalHistory)
        }
    }

    private func persistActiveSessionOnIOQueue(_ session: StabilitySessionState) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(session) else { return }
        try? FileManager.default.createDirectory(at: storageDirectoryURL, withIntermediateDirectories: true)
        try? data.write(to: activeSessionFileURL, options: .atomic)
    }

    private func removeActiveSessionFileOnIOQueue() {
        try? FileManager.default.removeItem(at: activeSessionFileURL)
    }

    private func persistHistoryOnIOQueue(_ history: [StabilityTerminationReport]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(history) else { return }
        try? FileManager.default.createDirectory(at: storageDirectoryURL, withIntermediateDirectories: true)
        try? data.write(to: historyFileURL, options: .atomic)
    }
}
