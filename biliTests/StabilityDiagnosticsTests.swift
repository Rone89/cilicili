import Foundation
import XCTest

@testable import bili

final class StabilityDiagnosticsTests: XCTestCase {
    private func makeSession(
        sessionID: String = "session-1",
        appVersion: String = "2.3.1",
        buildNumber: String = "1353",
        appState: String = "foreground",
        isCleanExit: Bool = false,
        peakFootprintMB: Double = 320,
        minAvailableMB: Double = 640,
        memoryWarningCount: Int = 0,
        displayMode: String = "Duo展开内屏 1024×768",
        activeRoute: String = "视频 BV1xx411c7mD q80"
    ) -> StabilitySessionState {
        let now = Date(timeIntervalSince1970: 1_798_600_000)
        let sample = StabilityMemorySample(
            timestamp: now,
            uptimeSeconds: 155,
            footprintMB: peakFootprintMB,
            availableMB: minAvailableMB,
            thermalState: "温热",
            lowPowerMode: false,
            displayMode: displayMode,
            activeRoute: activeRoute)
        return StabilitySessionState(
            sessionID: sessionID,
            appVersion: appVersion,
            buildNumber: buildNumber,
            osVersion: "27.1",
            deviceModel: "iPhone19,1",
            startedAt: now.addingTimeInterval(-155),
            lastHeartbeatAt: now,
            uptimeSeconds: 155,
            appState: appState,
            isCleanExit: isCleanExit,
            peakFootprintMB: peakFootprintMB,
            minAvailableMB: minAvailableMB,
            memoryWarningCount: memoryWarningCount,
            lastDisplayMode: displayMode,
            lastActiveRoute: activeRoute,
            latestMemory: sample,
            recentMemoryTrend: [sample],
            breadcrumbs: [
                StabilityBreadcrumb(timestamp: now, uptimeSeconds: 150, category: "route", message: "进入 \(activeRoute)")
            ])
    }

    func testClassifierIgnoresCleanExitBackgroundAndVersionChanges() {
        let clean = makeSession(isCleanExit: true)
        XCTAssertNil(
            StabilityTerminationClassifier.classify(
                previous: clean, currentAppVersion: "2.3.1", currentBuildNumber: "1353"))

        let background = makeSession(appState: "background")
        XCTAssertNil(
            StabilityTerminationClassifier.classify(
                previous: background, currentAppVersion: "2.3.1", currentBuildNumber: "1353"))

        let differentBuild = makeSession(buildNumber: "1352")
        XCTAssertNil(
            StabilityTerminationClassifier.classify(
                previous: differentBuild, currentAppVersion: "2.3.1", currentBuildNumber: "1353"))

        let differentVersion = makeSession(appVersion: "2.3.0")
        XCTAssertNil(
            StabilityTerminationClassifier.classify(
                previous: differentVersion, currentAppVersion: "2.3.1", currentBuildNumber: "1353"))
    }

    func testClassifierDetectsProbableForegroundOOM() {
        let warned = makeSession(peakFootprintMB: 420, minAvailableMB: 520, memoryWarningCount: 1)
        XCTAssertEqual(
            StabilityTerminationClassifier.classify(
                previous: warned, currentAppVersion: "2.3.1", currentBuildNumber: "1353"),
            .probableForegroundOOM)

        let lowAvailable = makeSession(peakFootprintMB: 420, minAvailableMB: 120, memoryWarningCount: 0)
        XCTAssertEqual(
            StabilityTerminationClassifier.classify(
                previous: lowAvailable, currentAppVersion: "2.3.1", currentBuildNumber: "1353"),
            .probableForegroundOOM)

        let highFootprint = makeSession(peakFootprintMB: 960, minAvailableMB: 420, memoryWarningCount: 0)
        XCTAssertEqual(
            StabilityTerminationClassifier.classify(
                previous: highFootprint, currentAppVersion: "2.3.1", currentBuildNumber: "1353"),
            .probableForegroundOOM)
    }

    func testClassifierDetectsProbableForegroundWatchdogOrCrashWhenMemoryHealthy() {
        let healthy = makeSession(peakFootprintMB: 310, minAvailableMB: 680, memoryWarningCount: 0)
        XCTAssertEqual(
            StabilityTerminationClassifier.classify(
                previous: healthy, currentAppVersion: "2.3.1", currentBuildNumber: "1353"),
            .probableForegroundWatchdogOrCrash)
    }

    func testMonitoringDefaultsOffAndWritesNothingUntilEnabled() throws {
        let suiteName = "StabilityDiagnosticsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StabilityDiagnosticsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let activeURL = tempDir.appendingPathComponent("active-session-v1.json")
        let coordinator = StabilityDiagnosticsCoordinator(
            storageDirectoryURL: tempDir,
            userDefaults: defaults,
            appVersion: "2.3.1",
            buildNumber: "1354",
            osVersion: "27.1",
            deviceModel: "iPhone19,1",
            isRunningXCTests: true)

        XCTAssertFalse(coordinator.isMonitoringEnabled)
        coordinator.startSynchronouslyForTesting()
        coordinator.updateDisplayMode("Duo展开内屏 1024×768")
        coordinator.updateActiveRoute("标签:首页")
        coordinator.handleMemoryWarning()
        coordinator.flushIOForTesting()

        XCTAssertFalse(FileManager.default.fileExists(atPath: activeURL.path))
        let disabledSnapshot = coordinator.liveSnapshot(samplingNow: false)
        XCTAssertFalse(disabledSnapshot.isMonitoringEnabled)
        XCTAssertTrue(disabledSnapshot.breadcrumbs.isEmpty)
        XCTAssertEqual(disabledSnapshot.memoryWarningCount, 0)
        XCTAssertEqual(disabledSnapshot.displayMode, "Duo展开内屏 1024×768")

        coordinator.setMonitoringEnabled(true)
        coordinator.flushIOForTesting()
        XCTAssertTrue(coordinator.isMonitoringEnabled)
        XCTAssertTrue(defaults.bool(forKey: StabilityDiagnosticsCoordinator.monitoringEnabledDefaultsKey))
        XCTAssertTrue(FileManager.default.fileExists(atPath: activeURL.path))

        coordinator.setMonitoringEnabled(false)
        coordinator.flushIOForTesting()
        XCTAssertFalse(coordinator.isMonitoringEnabled)
        XCTAssertFalse(defaults.bool(forKey: StabilityDiagnosticsCoordinator.monitoringEnabledDefaultsKey))
        XCTAssertFalse(FileManager.default.fileExists(atPath: activeURL.path))
    }

    func testCoordinatorArchivesUncleanForegroundSessionFormatsReportAndClearsHistory() throws {
        let suiteName = "StabilityDiagnosticsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.set(true, forKey: StabilityDiagnosticsCoordinator.monitoringEnabledDefaultsKey)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StabilityDiagnosticsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let previous = makeSession(
            sessionID: "duo-oom-session",
            appVersion: "2.3.1",
            buildNumber: "1354",
            peakFootprintMB: 980,
            minAvailableMB: 110,
            memoryWarningCount: 2,
            displayMode: "Duo展开内屏 1024×768",
            activeRoute: "视频 BV1xx411c7mD q80")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let activeURL = tempDir.appendingPathComponent("active-session-v1.json")
        try encoder.encode(previous).write(to: activeURL, options: .atomic)

        let coordinator = StabilityDiagnosticsCoordinator(
            storageDirectoryURL: tempDir,
            userDefaults: defaults,
            appVersion: "2.3.1",
            buildNumber: "1354",
            osVersion: "27.1",
            deviceModel: "iPhone19,1",
            isRunningXCTests: true)
        coordinator.startSynchronouslyForTesting()
        coordinator.updateDisplayMode("Duo合盖外屏 390×844")
        coordinator.updateActiveRoute("标签:首页")

        let snapshot = coordinator.liveSnapshot(samplingNow: false)
        XCTAssertTrue(snapshot.isMonitoringEnabled)
        XCTAssertEqual(snapshot.history.count, 1)
        XCTAssertEqual(snapshot.history.first?.id, "duo-oom-session")
        XCTAssertEqual(snapshot.history.first?.classification, .probableForegroundOOM)
        XCTAssertEqual(snapshot.history.first?.lastDisplayMode, "Duo展开内屏 1024×768")
        XCTAssertEqual(snapshot.displayMode, "Duo合盖外屏 390×844")
        XCTAssertEqual(snapshot.activeRoute, "标签:首页")

        let reportText = StabilityDiagnosticsReportFormatter.formattedTextReport(snapshot: snapshot)
        XCTAssertTrue(reportText.contains("cilicili 闪退与内存水位诊断报告"))
        XCTAssertTrue(reportText.contains("后台静默监控: 已开启"))
        XCTAssertTrue(reportText.contains("Duo展开内屏 1024×768"))
        XCTAssertTrue(reportText.contains("疑似前台内存 OOM"))

        let exportData = StabilityDiagnosticsReportFormatter.exportPayloadData(snapshot: snapshot)
        let exportString = String(decoding: exportData, as: UTF8.self)
        XCTAssertTrue(exportString.contains("RAW HISTORY JSON"))
        XCTAssertTrue(exportString.contains("duo-oom-session"))

        coordinator.clearHistory()
        XCTAssertTrue(coordinator.liveSnapshot(samplingNow: false).history.isEmpty)
    }

    @MainActor
    func testMineSearchCatalogMatchesStabilityDiagnosticsKeywords() {
        XCTAssertTrue(MineSearchCatalog.search("闪退").contains { $0.id == "developer-diagnostics" })
        XCTAssertTrue(MineSearchCatalog.search("内存水位").contains { $0.id == "developer-diagnostics" })
        XCTAssertTrue(MineSearchCatalog.search("后台静默监控").contains { $0.id == "developer-diagnostics" })
        XCTAssertTrue(MineSearchCatalog.search("Jetsam").contains { $0.id == "developer-diagnostics" })
    }
}
