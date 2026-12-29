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
        XCTAssertFalse(
            DanmakuGlyphRasterPolicy.usesSimplifiedSingleStroke(isPowerConstrained: false, isLoadShedding: false))
        XCTAssertTrue(
            DanmakuGlyphRasterPolicy.usesSimplifiedSingleStroke(isPowerConstrained: true, isLoadShedding: false))
        XCTAssertTrue(
            DanmakuGlyphRasterPolicy.usesSimplifiedSingleStroke(isPowerConstrained: false, isLoadShedding: true))

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
        let view = DanmakuSynchronizedLayerView(frame: window.bounds)
        XCTAssertFalse(view.debugHasActiveSmartMaskTimer, "智能防挡蒙版已由 CAKeyframeAnimation 离线驱动，不应启用主线程定时器")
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

    func testPlaybackCodecPolicyHardwareProbeConstantsRemainConsistent() {
        let probe = PlaybackCodecPolicy.av1HardwareDecodeProbe
        XCTAssertEqual(PlaybackCodecPolicy.av1HardwareDecodeProbe, probe)
        XCTAssertEqual(PlaybackCodecPolicy.canDecodeAV1, probe.isSupported)
        #if targetEnvironment(simulator)
            XCTAssertEqual(probe, .simulator)
            XCTAssertFalse(PlaybackCodecPolicy.canDecodeAV1)
            XCTAssertTrue(PlaybackCodecPolicy.canDecodeHEVC)
            XCTAssertFalse(PlaybackCodecPolicy.canDecodeHDRVideo)
        #else
            XCTAssertEqual(PlaybackCodecPolicy.canDecodeHDRVideo, PlaybackCodecPolicy.canDecodeHEVC)
        #endif
    }

    @MainActor
    func testPlaybackPolicyStandardDefaultsCacheHitsInvalidatesAndIsolatesCustomSuites() {
        let standard = UserDefaults.standard
        let previousCodec = standard.object(forKey: VideoCodecPreference.storageKey)
        let previousHardware = standard.object(forKey: PlaybackHardwareDecodePolicy.storageKey)
        let previousBackupAudio = standard.object(forKey: PlaybackAudioURLPolicy.storageKey)
        defer {
            if let previousCodec {
                standard.set(previousCodec, forKey: VideoCodecPreference.storageKey)
            } else {
                standard.removeObject(forKey: VideoCodecPreference.storageKey)
            }
            if let previousHardware {
                standard.set(previousHardware, forKey: PlaybackHardwareDecodePolicy.storageKey)
            } else {
                standard.removeObject(forKey: PlaybackHardwareDecodePolicy.storageKey)
            }
            if let previousBackupAudio {
                standard.set(previousBackupAudio, forKey: PlaybackAudioURLPolicy.storageKey)
            } else {
                standard.removeObject(forKey: PlaybackAudioURLPolicy.storageKey)
            }
            PlaybackStandardDefaultsPolicyCache.shared.invalidateAll()
            PlayerSettings.shared.reload()
        }

        standard.set(VideoCodecPreference.forceHEVC.rawValue, forKey: VideoCodecPreference.storageKey)
        standard.set(false, forKey: PlaybackHardwareDecodePolicy.storageKey)
        standard.set(true, forKey: PlaybackAudioURLPolicy.storageKey)
        PlaybackStandardDefaultsPolicyCache.shared.invalidateAll()

        let statsBeforeColdReads = PlaybackStandardDefaultsPolicyCache.shared.cacheStatsForTesting
        XCTAssertEqual(VideoCodecPreference.stored(), .forceHEVC)
        XCTAssertFalse(PlaybackHardwareDecodePolicy.stored())
        XCTAssertTrue(PlaybackAudioURLPolicy.stored())
        let statsAfterColdReads = PlaybackStandardDefaultsPolicyCache.shared.cacheStatsForTesting
        XCTAssertEqual(statsAfterColdReads.misses - statsBeforeColdReads.misses, 3)

        XCTAssertEqual(VideoCodecPreference.stored(), .forceHEVC)
        XCTAssertFalse(PlaybackHardwareDecodePolicy.stored())
        XCTAssertTrue(PlaybackAudioURLPolicy.stored())
        let statsAfterWarmReads = PlaybackStandardDefaultsPolicyCache.shared.cacheStatsForTesting
        XCTAssertEqual(statsAfterWarmReads.hits - statsAfterColdReads.hits, 3)
        XCTAssertEqual(statsAfterWarmReads.misses, statsAfterColdReads.misses)

        // Direct UserDefaults.standard mutations must synchronously invalidate cached values.
        standard.set(VideoCodecPreference.forceH264.rawValue, forKey: VideoCodecPreference.storageKey)
        standard.set(true, forKey: PlaybackHardwareDecodePolicy.storageKey)
        standard.set(false, forKey: PlaybackAudioURLPolicy.storageKey)
        XCTAssertEqual(VideoCodecPreference.stored(), .forceH264)
        XCTAssertTrue(PlaybackHardwareDecodePolicy.stored())
        XCTAssertFalse(PlaybackAudioURLPolicy.stored())

        // PlayerSettings mutations on .standard must reflect immediately in stored().
        let settings = PlayerSettings(userDefaults: standard)
        settings.setVideoCodecPreference(.forceHEVC)
        settings.setForceHardwareDecodeEnabled(false)
        XCTAssertEqual(VideoCodecPreference.stored(), .forceHEVC)
        XCTAssertFalse(PlaybackHardwareDecodePolicy.stored())

        // Custom UserDefaults suites must be 100% isolated from the .standard cache.
        let suiteName = "PhaseSixPolicyIsolation.\(UUID().uuidString)"
        let customDefaults = UserDefaults(suiteName: suiteName)!
        customDefaults.removePersistentDomain(forName: suiteName)
        defer { customDefaults.removePersistentDomain(forName: suiteName) }

        customDefaults.set(VideoCodecPreference.forceH264.rawValue, forKey: VideoCodecPreference.storageKey)
        customDefaults.set(true, forKey: PlaybackHardwareDecodePolicy.storageKey)
        customDefaults.set(true, forKey: PlaybackAudioURLPolicy.storageKey)

        let statsBeforeCustomReads = PlaybackStandardDefaultsPolicyCache.shared.cacheStatsForTesting
        XCTAssertEqual(VideoCodecPreference.stored(in: customDefaults), .forceH264)
        XCTAssertTrue(PlaybackHardwareDecodePolicy.stored(in: customDefaults))
        XCTAssertTrue(PlaybackAudioURLPolicy.stored(in: customDefaults))
        let statsAfterCustomReads = PlaybackStandardDefaultsPolicyCache.shared.cacheStatsForTesting
        XCTAssertEqual(statsAfterCustomReads.hits, statsBeforeCustomReads.hits)
        XCTAssertEqual(statsAfterCustomReads.misses, statsBeforeCustomReads.misses)

        // Standard cache must remain unaffected by custom suite values.
        XCTAssertEqual(VideoCodecPreference.stored(), .forceHEVC)
        XCTAssertFalse(PlaybackHardwareDecodePolicy.stored())
        XCTAssertFalse(PlaybackAudioURLPolicy.stored())

        // Explicit non-default supportsAV1Decode bypasses the .standard cache cleanly.
        standard.removeObject(forKey: VideoCodecPreference.storageKey)
        let oppositeAV1 = !PlaybackCodecPolicy.canDecodeAV1
        XCTAssertEqual(
            VideoCodecPreference.stored(in: standard, supportsAV1Decode: oppositeAV1),
            VideoCodecPreference.defaultPreference(supportsAV1Decode: oppositeAV1))
    }

    func testPlayURLDataQualityChecksReusePlayVariantsConsistently() {
        let video80 = DASHStream(
            id: 80, url: URL(string: "https://upos-sz-mirrorcos.bilivideo.com/v80.m4s")!, bandwidth: 3_000_000,
            codecs: "avc1.64002a", codecid: 7, width: 1920, height: 1080, frameRate: "30", mimeType: "video/mp4")
        let audio = DASHStream(
            id: 30280, url: URL(string: "https://upos-sz-mirrorcos.bilivideo.com/a.m4s")!, bandwidth: 192_000,
            codecs: "mp4a.40.2", codecid: nil, mimeType: "audio/mp4")
        let playURL = PlayURLData(
            code: 0, message: nil, durl: nil, dash: DASHInfo(duration: 120, video: [video80], audio: [audio]),
            quality: 80, acceptQuality: [112, 80], acceptDescription: ["高清 1080P+", "高清 1080P"],
            supportFormats: nil, lastPlayTime: nil, lastPlayCID: nil)

        XCTAssertTrue(playURL.hasPlayableMediaQuality(80))
        XCTAssertFalse(playURL.hasPlayableMediaQuality(112))
        XCTAssertFalse(playURL.shouldRefetchForPreferredQuality(80))
        XCTAssertTrue(playURL.shouldRefetchForPreferredQuality(112))
        XCTAssertFalse(playURL.withVerifiedUnavailableAboveQuality(80).shouldRefetchForPreferredQuality(112))
    }

    func testPreferenceStoresPrewarmAndThrottleHLSSourceTrimExpired() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "phase6-p0-3-pref-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let urlStore = PlaybackURLPreferenceStore(
            storeURL: tempDir.appendingPathComponent("PlaybackURLPreferenceScores.json"))
        XCTAssertFalse(urlStore.isStoreLoadedForTesting)
        urlStore.prewarmAsync()
        urlStore.prewarmAsync()
        for _ in 0..<100 where !urlStore.isStoreLoadedForTesting {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(urlStore.isStoreLoadedForTesting, "prewarmAsync 应在后台队列完成一次异步加载")

        XCTAssertEqual(HLSSourcePreferenceCache.trimExpiredThrottleInterval, 60)
        let hlsCache = HLSSourcePreferenceCache(directory: tempDir)
        let loadedBeforePrewarm = await hlsCache.isStoreLoadedForTesting
        XCTAssertFalse(loadedBeforePrewarm)
        await hlsCache.prewarm()
        let loadedAfterPrewarm = await hlsCache.isStoreLoadedForTesting
        XCTAssertTrue(loadedAfterPrewarm)
        let trimCountAfterPrewarm = await hlsCache.trimExpiredExecutionCountForTesting
        XCTAssertEqual(trimCountAfterPrewarm, 1)

        let urlA = URL(string: "https://upos-sz-mirrorcos.bilivideo.com/p0-a.m4s")!
        let urlB = URL(string: "https://upos-sz-mirrorhw.bilivideo.com/p0-b.m4s")!
        for _ in 0..<5 {
            _ = await hlsCache.preferredURLs(for: [urlA, urlB], networkClass: .wifi)
        }
        let trimCountWithinWindow = await hlsCache.trimExpiredExecutionCountForTesting
        XCTAssertEqual(trimCountWithinWindow, 1, "60 秒节流窗口内重复 preferredURLs 不应重复全量 trimExpired")

        await hlsCache.setLastTrimExpiredAtForTesting(Date().addingTimeInterval(-61))
        _ = await hlsCache.preferredURLs(for: [urlA, urlB], networkClass: .wifi)
        let trimCountAfterWindow = await hlsCache.trimExpiredExecutionCountForTesting
        XCTAssertEqual(trimCountAfterWindow, 2, "超过 60 秒窗口后应触发下一次 trimExpired")

        _ = await hlsCache.preferredURLs(for: [urlA, urlB], networkClass: .wifi)
        let trimCountAfterSecondBurst = await hlsCache.trimExpiredExecutionCountForTesting
        XCTAssertEqual(trimCountAfterSecondBurst, 2)
    }
}
