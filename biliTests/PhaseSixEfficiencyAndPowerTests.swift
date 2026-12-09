import AVFoundation
import CryptoKit
import QuartzCore
import UIKit
import XCTest

@testable import bili

final class PhaseSixEfficiencyAndPowerTests: XCTestCase {
    @MainActor
    func testControlsVisibilitySyncPolicyCapsAt60HzAndPreventsInfiniteSpinWhenUnattached() {
        let range = VideoDetailShellSurfaceHost.PlayerControlsVisibilitySyncPolicy.displayLinkFrameRateRange
        XCTAssertEqual(range, CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60))
        XCTAssertLessThanOrEqual(range.maximum, 60)

        XCTAssertTrue(
            VideoDetailShellSurfaceHost.PlayerControlsVisibilitySyncPolicy.shouldKeepDisplayLinkRunning(
                hasControlsHierarchy: false, isAnimating: false, alphaDelta: 0, settleFramesRemaining: 3))
        XCTAssertFalse(
            VideoDetailShellSurfaceHost.PlayerControlsVisibilitySyncPolicy.shouldKeepDisplayLinkRunning(
                hasControlsHierarchy: false, isAnimating: false, alphaDelta: 0, settleFramesRemaining: 0))
        XCTAssertTrue(
            VideoDetailShellSurfaceHost.PlayerControlsVisibilitySyncPolicy.shouldKeepDisplayLinkRunning(
                hasControlsHierarchy: true, isAnimating: true, alphaDelta: 0, settleFramesRemaining: 0))
        XCTAssertTrue(
            VideoDetailShellSurfaceHost.PlayerControlsVisibilitySyncPolicy.shouldKeepDisplayLinkRunning(
                hasControlsHierarchy: true, isAnimating: false, alphaDelta: 0.05, settleFramesRemaining: 0))
        XCTAssertFalse(
            VideoDetailShellSurfaceHost.PlayerControlsVisibilitySyncPolicy.shouldKeepDisplayLinkRunning(
                hasControlsHierarchy: true, isAnimating: false, alphaDelta: 0.001, settleFramesRemaining: 0))
    }

    @MainActor
    func testRefreshRateManagerPauses120HzUnderLowPowerAndThermalStress() {
        let manager = RefreshRateManager(observesApplicationLifecycle: false)
        defer { manager.disableForce120Hz() }

        manager.setForce120HzEnabled(true, persists: false)
        XCTAssertTrue(manager.isDisplayLinkActive)
        XCTAssertFalse(manager.isPausedForPowerOrThermalConstraint)

        manager.updatePowerAndThermalConstraint(isLowPowerMode: true, thermalState: .nominal)
        XCTAssertTrue(manager.isPausedForPowerOrThermalConstraint)
        XCTAssertFalse(manager.isDisplayLinkActive)

        manager.updatePowerAndThermalConstraint(isLowPowerMode: false, thermalState: .fair)
        XCTAssertFalse(manager.isPausedForPowerOrThermalConstraint)
        XCTAssertTrue(manager.isDisplayLinkActive)

        manager.updatePowerAndThermalConstraint(isLowPowerMode: false, thermalState: .serious)
        XCTAssertTrue(manager.isPausedForPowerOrThermalConstraint)
        XCTAssertFalse(manager.isDisplayLinkActive)

        manager.updatePowerAndThermalConstraint(isLowPowerMode: false, thermalState: .critical)
        XCTAssertTrue(manager.isPausedForPowerOrThermalConstraint)
        XCTAssertFalse(manager.isDisplayLinkActive)

        manager.handleAppWillResignActive()
        manager.updatePowerAndThermalConstraint(isLowPowerMode: false, thermalState: .nominal)
        XCTAssertFalse(manager.isPausedForPowerOrThermalConstraint)
        XCTAssertTrue(manager.isPausedForAppLifecycle)
        XCTAssertFalse(manager.isDisplayLinkActive)

        manager.handleAppDidBecomeActive()
        XCTAssertTrue(manager.isDisplayLinkActive)
    }

    @MainActor
    func testDanmakuSchedulerSuspendsWhenIdleAndThrottlesSmartMaskUnderPowerConstraint() throws {
        let normalMask = DanmakuSynchronizedLayerView.smartMaskRefreshCadence(isPowerConstrained: false)
        let constrainedMask = DanmakuSynchronizedLayerView.smartMaskRefreshCadence(isPowerConstrained: true)
        XCTAssertEqual(normalMask.interval, 1.0 / 15.0, accuracy: 0.0001)
        XCTAssertEqual(constrainedMask.interval, 1.0 / 8.0, accuracy: 0.0001)
        XCTAssertGreaterThan(constrainedMask.interval, normalMask.interval)
        XCTAssertGreaterThan(constrainedMask.tolerance, normalMask.tolerance)

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
        let view = DanmakuSynchronizedLayerView(frame: window.bounds)
        window.addSubview(view)
        window.isHidden = false
        defer {
            view.stop()
            view.removeFromSuperview()
            window.isHidden = true
        }

        let settings = DanmakuSettings(hidesInPortrait: false)
        let sampleItem = DanmakuItem(id: "p6-idle-1", time: 2.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "能效测试")

        view.setClockMode(.standalone)
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [], itemsRevision: 1, currentTime: 0, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
            settings: settings, topInset: 0, bottomInset: 0))
        XCTAssertFalse(view.debugHasActiveStandaloneScheduler, "无弹幕时不应运行 4Hz 独立定时器")

        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [sampleItem], itemsRevision: 2, currentTime: 0, isPlaying: false, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
            settings: settings, topInset: 0, bottomInset: 0))
        XCTAssertFalse(view.debugHasActiveStandaloneScheduler, "暂停播放时不应运行 4Hz 独立定时器")

        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [sampleItem], itemsRevision: 2, currentTime: 0, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
            settings: settings, topInset: 0, bottomInset: 0))
        XCTAssertTrue(view.debugHasActiveStandaloneScheduler, "播放且存在弹幕时应激活调度器")

        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [sampleItem], itemsRevision: 2, currentTime: 0, isPlaying: true, playbackRate: 1.0,
            isEnabled: false, hasPresentedPlayback: true, isLoadShedding: false,
            settings: settings, topInset: 0, bottomInset: 0))
        XCTAssertFalse(view.debugHasActiveStandaloneScheduler, "关闭弹幕后应立即移除定时器")

        let player = AVPlayer(playerItem: AVPlayerItem(url: URL(string: "https://example.com/demo.m3u8")!))
        view.setClockMode(.avPlayer)
        view.attachPlaybackPlayer(player)
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [], itemsRevision: 3, currentTime: 0, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
            settings: settings, topInset: 0, bottomInset: 0))
        XCTAssertFalse(view.debugHasActivePlayerTimeObserver, "无弹幕且无智能遮罩时不应挂载 4Hz 播放器时间观察器")

        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [sampleItem], itemsRevision: 4, currentTime: 0, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
            settings: settings, topInset: 0, bottomInset: 0))
        XCTAssertTrue(view.debugHasActivePlayerTimeObserver, "有弹幕时应挂载播放器时间观察器")
    }

    func testPlayerPlaybackPollingPolicyCoalescesTimersAndExtendsPausedIdleInterval() {
        let seekingInterval = PlayerPlaybackPollingPolicy.refreshInterval(
            isUserSeeking: true, isTransitional: false, hasActiveSponsorBlock: false,
            isActivelyPlaying: true, playbackRate: 1.0, isPowerConstrained: false)
        XCTAssertEqual(seekingInterval, 0.04, accuracy: 0.001)
        XCTAssertEqual(PlayerPlaybackPollingPolicy.timerTolerance(for: seekingInterval), 0.01, accuracy: 0.001)

        let normalPlaying = PlayerPlaybackPollingPolicy.refreshInterval(
            isUserSeeking: false, isTransitional: false, hasActiveSponsorBlock: false,
            isActivelyPlaying: true, playbackRate: 1.0, isPowerConstrained: false)
        let constrainedPlaying = PlayerPlaybackPollingPolicy.refreshInterval(
            isUserSeeking: false, isTransitional: false, hasActiveSponsorBlock: false,
            isActivelyPlaying: true, playbackRate: 1.0, isPowerConstrained: true)
        XCTAssertEqual(normalPlaying, 1.2, accuracy: 0.001)
        XCTAssertEqual(constrainedPlaying, 1.5, accuracy: 0.001)
        XCTAssertGreaterThan(PlayerPlaybackPollingPolicy.timerTolerance(for: normalPlaying), 0.2)

        let pausedNormal = PlayerPlaybackPollingPolicy.refreshInterval(
            isUserSeeking: false, isTransitional: false, hasActiveSponsorBlock: false,
            isActivelyPlaying: false, playbackRate: 1.0, isPowerConstrained: false)
        let pausedConstrained = PlayerPlaybackPollingPolicy.refreshInterval(
            isUserSeeking: false, isTransitional: false, hasActiveSponsorBlock: false,
            isActivelyPlaying: false, playbackRate: 1.0, isPowerConstrained: true)
        XCTAssertEqual(pausedNormal, 5.0, accuracy: 0.001)
        XCTAssertEqual(pausedConstrained, 8.0, accuracy: 0.001)
        XCTAssertEqual(PlayerPlaybackPollingPolicy.timerTolerance(for: pausedNormal), 0.8, accuracy: 0.001)
    }

    func testRemoteImageDecodePoolAdaptsConcurrencyAndECoreQoSUnderConstraints() {
        defer { _ = RemoteImageDecodePool.applyAdaptiveEnvironment(PlaybackEnvironment.current) }

        let wifiNormal = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
        let wifiProfile = RemoteImageDecodePool.ExecutionProfile.resolved(for: wifiNormal, processorCount: 8)
        XCTAssertEqual(wifiProfile.maxConcurrentOperations, 6)
        XCTAssertEqual(wifiProfile.visibleQualityOfService, .userInitiated)
        XCTAssertEqual(wifiProfile.prefetchQualityOfService, .utility)

        let cellularNormal = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .fair)
        let cellularProfile = RemoteImageDecodePool.ExecutionProfile.resolved(for: cellularNormal, processorCount: 8)
        XCTAssertEqual(cellularProfile.maxConcurrentOperations, 4)
        XCTAssertEqual(cellularProfile.visibleQualityOfService, .userInitiated)

        let lowPower = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: true, isThermallyConstrained: false, thermalPressure: .nominal)
        let lowPowerProfile = RemoteImageDecodePool.applyAdaptiveEnvironment(lowPower, processorCount: 8)
        XCTAssertEqual(lowPowerProfile.maxConcurrentOperations, 2)
        XCTAssertEqual(lowPowerProfile.visibleQualityOfService, .utility)
        XCTAssertEqual(lowPowerProfile.prefetchQualityOfService, .background)
        XCTAssertEqual(RemoteImageDecodePool.currentMaxConcurrentOperationCount, 2)

        let thermalSerious = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: true, thermalPressure: .elevated)
        let thermalProfile = RemoteImageDecodePool.ExecutionProfile.resolved(for: thermalSerious, processorCount: 8)
        XCTAssertEqual(thermalProfile.maxConcurrentOperations, 2)
        XCTAssertEqual(thermalProfile.visibleQualityOfService, .utility)
        XCTAssertEqual(thermalProfile.prefetchQualityOfService, .background)
    }

    func testCoalescedDiagnosticsAndPreferencePersistenceWithBackgroundFlush() async throws {
        XCTAssertEqual(PlayerDiagnosticsFileWriter.defaultFlushDelayNanoseconds, 3_000_000_000)
        XCTAssertEqual(PlayerDiagnosticsFileWriter.defaultMaximumPendingLineCount, 96)
        XCTAssertEqual(PlayerPerformanceStore.persistDebounceNanoseconds, 3_000_000_000)
        XCTAssertEqual(HLSSourcePreferenceCache.persistDebounceNanoseconds, 8_000_000_000)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "phase6-efficiency-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let logWriter = PlayerDiagnosticsFileWriter(
            fileName: "diag-test.log", directoryURL: tempDir,
            flushDelayNanoseconds: 10_000_000_000, maximumPendingLineCount: 96)
        await logWriter.enqueue("line-1")
        await logWriter.enqueue("line-2")
        let pendingBeforeFlush = await logWriter.pendingLineCount
        XCTAssertEqual(pendingBeforeFlush, 2)
        let logURL = tempDir.appendingPathComponent("diag-test.log")
        XCTAssertFalse(FileManager.default.fileExists(atPath: logURL.path), "防抖期内不应提前触发磁盘写入")

        await logWriter.flushNow()
        let pendingAfterFlush = await logWriter.pendingLineCount
        XCTAssertEqual(pendingAfterFlush, 0)
        let persistedLog = try String(contentsOf: logURL, encoding: .utf8)
        XCTAssertTrue(persistedLog.contains("line-1"))
        XCTAssertTrue(persistedLog.contains("line-2"))

        let prefCache = HLSSourcePreferenceCache(directory: tempDir)
        let urlA = URL(string: "https://upos-sz-mirrorcos.bilivideo.com/a.m4s")!
        let urlB = URL(string: "https://upos-sz-mirrorhw.bilivideo.com/b.m4s")!
        await prefCache.recordPreferredURL(urlB, for: [urlA, urlB], networkClass: .wifi)
        let prefFile = tempDir.appendingPathComponent("HLSSourcePreferenceCache-v2.json")
        let scoreFile = tempDir.appendingPathComponent("HLSSourceScores-v2.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: prefFile.path), "8 秒防抖窗口内不应立刻落盘")
        await prefCache.flushPendingPersist()
        XCTAssertTrue(FileManager.default.fileExists(atPath: prefFile.path), "退后台刷盘应立刻持久化优选线路")
        XCTAssertTrue(FileManager.default.fileExists(atPath: scoreFile.path), "退后台刷盘应同步持久化节点评分")
        let reloadedCache = HLSSourcePreferenceCache(directory: tempDir)
        let reloadedOrder = await reloadedCache.preferredURLs(for: [urlA, urlB], networkClass: .wifi)
        XCTAssertEqual(reloadedOrder.first, urlB, "刷盘后新实例应读回最新优选线路")

        await MainActor.run {
            let store = PlayerPerformanceStore.shared
            store.clear()
            defer { store.clear() }
            store.record(.routeOpen, metricsID: "BV1P6A000001", title: "A")
            store.record(.routeOpen, metricsID: "BV1P6B000002", title: "B")
            store.record(.playURLLoaded, metricsID: "BV1P6A000001", title: "A")
            XCTAssertEqual(store.sessions.first?.id, "BV1P6A000001")
            XCTAssertTrue(store.hasPendingPersistenceForTesting)
            store.flushPendingPersistenceForBackground()
            XCTAssertFalse(store.hasPendingPersistenceForTesting)
        }
    }

    func testFastHexEncoderBVIDExtractionAndNetworkMetricsFastPath() {
        XCTAssertEqual(BiliFastHexEncoder.lowercaseHex([] as [UInt8]), "")
        let sampleBytes: [UInt8] = [0x00, 0x0a, 0x0f, 0x7f, 0x80, 0xfe, 0xff]
        XCTAssertEqual(BiliFastHexEncoder.lowercaseHex(sampleBytes), "000a0f7f80feff")

        let digest = SHA256.hash(data: Data("ccswift-phase6".utf8))
        let reference = digest.map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(BiliFastHexEncoder.lowercaseHex(digest), reference)

        XCTAssertEqual(
            BiliVideoID.extractBVID(from: "https://www.bilibili.com/video/BV1xx411c7mD?p=1"),
            "BV1xx411c7mD")
        XCTAssertNil(BiliVideoID.extractBVID(from: "https://api.bilibili.com/x/web-interface/index/top/feed/rcmd"))

        XCTAssertNil(
            BiliNetworkMetricsRecorder.metricsID(
                for: URL(string: "https://api.bilibili.com/x/web-interface/wbi/index/top/feed/rcmd?fresh_idx=1")!))
        XCTAssertEqual(
            BiliNetworkMetricsRecorder.metricsID(
                for: URL(string: "https://api.bilibili.com/x/player/wbi/playurl?bvid=BV1xx411c7mD&cid=123")!),
            "BV1xx411c7mD")
        XCTAssertEqual(
            BiliNetworkMetricsRecorder.metricsID(
                for: URL(string: "https://www.bilibili.com/video/BV1xx411c7mD/")!),
            "BV1xx411c7mD")
    }
}
