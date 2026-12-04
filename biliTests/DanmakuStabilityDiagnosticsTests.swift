import UIKit
import XCTest

@testable import bili

@MainActor final class DanmakuStabilityDiagnosticsTests: XCTestCase {
    func testSyntheticStressStreamIsSortedUniqueAndCoversMultipleModes() {
        let items = DanmakuStabilityStressStore.generateDeterministicStressItems(
            startTime: 12.0, duration: 60.0, generation: 3)
        XCTAssertGreaterThan(items.count, 1_000)
        var seenIDs = Set<String>()
        var previousTime = -1.0
        var hasRolling = false
        var hasColorful = false
        var hasVIP = false
        var hasTop = false
        var hasBottom = false
        for item in items {
            XCTAssertTrue(seenIDs.insert(item.id).inserted)
            XCTAssertGreaterThanOrEqual(item.time, previousTime)
            previousTime = item.time
            if item.isScrolling { hasRolling = true }
            if item.isColorful && !item.isVIPGradientColorful { hasColorful = true }
            if item.isVIPGradientColorful { hasVIP = true }
            if item.isTopAnchored { hasTop = true }
            if item.isBottomAnchored { hasBottom = true }
        }
        XCTAssertTrue(hasRolling && hasColorful && hasVIP && hasTop && hasBottom)
    }

    func testInspectorComputesFramePercentilesTelemetryDeltasAndExportableJSON() throws {
        DanmakuStabilityReportStore.shared.clear()
        DanmakuStabilityStressStore.shared.clear()

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
        view.setClockMode(.standalone)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(view)
        defer {
            _ = DanmakuStabilityInspector.shared.stop(completedNormally: false)
            DanmakuStabilityInspector.shared.dismissCompletionBanner()
            DanmakuStabilityStressStore.shared.clear()
            DanmakuStabilityReportStore.shared.clear()
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }

        view.layoutIfNeeded()
        let inspector = DanmakuStabilityInspector.shared
        inspector.start(mode: .syntheticStress60s, installDisplayLink: false)
        let stressOverlay = try XCTUnwrap(DanmakuStabilityStressStore.shared.activeOverlay)
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: stressOverlay.items, itemsRevision: stressOverlay.revision, currentTime: 0.5,
            isPlaying: true, playbackRate: 1.0, isEnabled: true, hasPresentedPlayback: true,
            isLoadShedding: false, settings: stressOverlay.settings, topInset: 0, bottomInset: 84))

        let step = 1.0 / 120.0
        var timestamp: CFTimeInterval = 100.0
        inspector.recordFrameTimestampForTesting(timestamp, targetDuration: step)
        for index in 1...600 {
            if index == 250 {
                timestamp += 0.020 // 微掉帧
            } else if index == 420 {
                timestamp += 0.042 // 明显卡顿 (>34ms)
            } else {
                timestamp += step
            }
            inspector.recordFrameTimestampForTesting(timestamp, targetDuration: step)
        }

        let report = try XCTUnwrap(inspector.stop(completedNormally: true))
        XCTAssertNil(DanmakuStabilityStressStore.shared.activeOverlay)
        XCTAssertFalse(inspector.isRunning)
        XCTAssertEqual(report.status, "completed")
        XCTAssertGreaterThanOrEqual(report.totalFrames, 600)
        XCTAssertGreaterThanOrEqual(report.microHitchCount, 2)
        XCTAssertEqual(report.severeHitchCount, 1)
        XCTAssertEqual(report.hangCount, 0)
        XCTAssertGreaterThanOrEqual(report.windows.count, 1)
        XCTAssertGreaterThan(report.peakActiveBullets, 0)
        XCTAssertGreaterThan(report.placedBulletsDelta, 0)
        XCTAssertTrue(report.exportText.contains("=== 弹幕稳定性巡检报告 ==="))

        let jsonMarker = "--- JSON ---\n"
        let jsonRange = try XCTUnwrap(report.exportText.range(of: jsonMarker))
        let jsonText = String(report.exportText[jsonRange.upperBound...])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(DanmakuStabilityReport.self, from: Data(jsonText.utf8))
        XCTAssertEqual(decoded.totalFrames, report.totalFrames)
        XCTAssertEqual(decoded.placedBulletsDelta, report.placedBulletsDelta)
        XCTAssertEqual(decoded.severeHitchCount, 1)
    }

    func testInspectorIgnoresIntentionalProMotionCadenceShiftsWithoutFalseHitches() throws {
        DanmakuStabilityReportStore.shared.clear()
        let inspector = DanmakuStabilityInspector.shared
        defer {
            _ = inspector.stop(completedNormally: false)
            inspector.dismissCompletionBanner()
            DanmakuStabilityReportStore.shared.clear()
        }

        inspector.start(mode: .continuousManual, installDisplayLink: false)
        let cadences: [CFTimeInterval] = [1.0 / 120.0, 1.0 / 60.0, 1.0 / 30.0, 0.0375, 1.0 / 24.0]
        var timestamp: CFTimeInterval = 200.0
        var nextDuration = cadences[0]
        inspector.recordFrameTimestampForTesting(
            timestamp, targetTimestamp: timestamp + nextDuration, targetDuration: nextDuration)
        for index in 1...300 {
            timestamp += nextDuration
            nextDuration = cadences[(index / 25) % cadences.count]
            inspector.recordFrameTimestampForTesting(
                timestamp, targetTimestamp: timestamp + nextDuration, targetDuration: nextDuration)
        }

        let report = try XCTUnwrap(inspector.stop(completedNormally: true))
        XCTAssertEqual(report.microHitchCount, 0)
        XCTAssertEqual(report.severeHitchCount, 0)
        XCTAssertEqual(report.hangCount, 0)
        XCTAssertEqual(report.hitchTimeRatioPromille, 0, accuracy: 0.001)
        XCTAssertEqual(report.verdict, .pass)
    }

    func testWarmupDelaySkipsMenuDismissalHitchesBeforeStartingMeasurement() throws {
        DanmakuStabilityReportStore.shared.clear()
        let inspector = DanmakuStabilityInspector.shared
        defer {
            _ = inspector.stop(completedNormally: false)
            inspector.dismissCompletionBanner()
            DanmakuStabilityReportStore.shared.clear()
        }

        inspector.start(mode: .continuousManual, installDisplayLink: false, warmupDelaySeconds: 0.6)
        let frame120 = 1.0 / 120.0
        // 模拟点击启动后前 0.6s 内的菜单收起卡顿与长停顿，应被预热宽限期完全忽略
        inspector.recordFrameTimestampForTesting(100.0, targetTimestamp: 100.0 + frame120, targetDuration: frame120)
        inspector.recordFrameTimestampForTesting(100.06, targetTimestamp: 100.06 + frame120, targetDuration: frame120)
        inspector.recordFrameTimestampForTesting(100.40, targetTimestamp: 100.40 + frame120, targetDuration: frame120)

        var timestamp: CFTimeInterval = 100.65
        inspector.recordFrameTimestampForTesting(timestamp, targetTimestamp: timestamp + frame120, targetDuration: frame120)
        for _ in 1...120 {
            timestamp += frame120
            inspector.recordFrameTimestampForTesting(
                timestamp, targetTimestamp: timestamp + frame120, targetDuration: frame120)
        }

        let report = try XCTUnwrap(inspector.stop(completedNormally: true))
        XCTAssertEqual(report.totalFrames, 120)
        XCTAssertEqual(report.microHitchCount, 0)
        XCTAssertEqual(report.severeHitchCount, 0)
        XCTAssertEqual(report.hangCount, 0)
        XCTAssertEqual(report.verdict, .pass)
    }

    func testInspectorAttributesDanmakuVsExternalSevereHitchesAndDecodesLegacyJSON() throws {
        DanmakuStabilityReportStore.shared.clear()
        let inspector = DanmakuStabilityInspector.shared
        defer {
            _ = inspector.stop(completedNormally: false)
            inspector.dismissCompletionBanner()
            DanmakuStabilityReportStore.shared.clear()
        }

        inspector.start(mode: .continuousManual, installDisplayLink: false)
        let frame120 = 1.0 / 120.0
        var timestamp: CFTimeInterval = 300.0
        inspector.recordFrameTimestampForTesting(timestamp, targetTimestamp: timestamp + frame120, targetDuration: frame120)

        // 1) 外部卡顿：无弹幕主线程耗时记录但迟滞 40ms
        timestamp += 0.048
        inspector.recordFrameTimestampForTesting(timestamp, targetTimestamp: timestamp + frame120, targetDuration: frame120)

        // 2) 弹幕关联卡顿：弹幕主线程耗时 6ms 且迟滞 40ms
        let workStart = DanmakuStabilityInspector.beginMainThreadWorkSample()
        DanmakuStabilityInspector.endMainThreadWorkSample(workStart - 0.006)
        timestamp += 0.048
        inspector.recordFrameTimestampForTesting(timestamp, targetTimestamp: timestamp + frame120, targetDuration: frame120)

        let report = try XCTUnwrap(inspector.stop(completedNormally: true))
        XCTAssertEqual(report.severeHitchCount, 2)
        XCTAssertEqual(report.danmakuSevereHitchCount, 1)
        XCTAssertEqual(report.externalSevereHitchCount, 1)
        XCTAssertGreaterThanOrEqual(report.maxDanmakuWorkMilliseconds ?? 0, 5.0)
        XCTAssertTrue(report.exportText.contains("卡顿归因:"))

        // 校验不含新增字段的旧 JSON 仍能兼容解码
        let jsonMarker = "--- JSON ---\n"
        let jsonRange = try XCTUnwrap(report.exportText.range(of: jsonMarker))
        var obj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(report.exportText[jsonRange.upperBound...].utf8)) as? [String: Any])
        obj.removeValue(forKey: "presentationMode")
        obj.removeValue(forKey: "maxDanmakuWorkMilliseconds")
        obj.removeValue(forKey: "danmakuSevereHitchCount")
        obj.removeValue(forKey: "externalSevereHitchCount")
        let legacyData = try JSONSerialization.data(withJSONObject: obj)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(DanmakuStabilityReport.self, from: legacyData)
        XCTAssertEqual(decoded.severeHitchCount, 2)
        XCTAssertNil(decoded.danmakuSevereHitchCount)
    }

    func testVerdictPassesZeroDanmakuHitchesWithMinorVRRStepsAndFailsMajorStalls() throws {
        DanmakuStabilityReportStore.shared.clear()
        let inspector = DanmakuStabilityInspector.shared
        defer {
            _ = inspector.stop(completedNormally: false)
            inspector.dismissCompletionBanner()
            DanmakuStabilityReportStore.shared.clear()
        }

        // 1) 6 次无弹幕关联的单帧 40ms VRR 步进（lateness ~31.7ms <= 42ms，占比 ~7.5‰ < 8.0‰），应判定 PASS
        inspector.start(mode: .continuousManual, installDisplayLink: false)
        let frame120 = 1.0 / 120.0
        var timestamp: CFTimeInterval = 400.0
        inspector.recordFrameTimestampForTesting(timestamp, targetTimestamp: timestamp + frame120, targetDuration: frame120)
        for index in 1...3_000 {
            if index.isMultiple(of: 500) {
                timestamp += 0.040
            } else {
                timestamp += frame120
            }
            inspector.recordFrameTimestampForTesting(timestamp, targetTimestamp: timestamp + frame120, targetDuration: frame120)
        }
        let vrrReport = try XCTUnwrap(inspector.stop(completedNormally: true))
        XCTAssertEqual(vrrReport.danmakuSevereHitchCount, 0)
        XCTAssertEqual(vrrReport.majorHitchCount, 0)
        XCTAssertEqual(vrrReport.verdict, .pass)

        // 2) 6 次 >50ms 跨帧卡顿（lateness ~51.7ms > 42ms），应判定 FAIL
        inspector.start(mode: .continuousManual, installDisplayLink: false)
        timestamp = 500.0
        inspector.recordFrameTimestampForTesting(timestamp, targetTimestamp: timestamp + frame120, targetDuration: frame120)
        for index in 1...600 {
            if index.isMultiple(of: 90) {
                timestamp += 0.060
            } else {
                timestamp += frame120
            }
            inspector.recordFrameTimestampForTesting(timestamp, targetTimestamp: timestamp + frame120, targetDuration: frame120)
        }
        let stallReport = try XCTUnwrap(inspector.stop(completedNormally: true))
        XCTAssertEqual(stallReport.majorHitchCount, 6)
        XCTAssertEqual(stallReport.verdict, .fail)
    }
}
