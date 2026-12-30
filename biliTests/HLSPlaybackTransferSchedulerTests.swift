import Foundation
import Network
import XCTest
import os

@testable import bili

final class HLSPlaybackTransferSchedulerTests: XCTestCase {
    private let wifiEnv = PlaybackEnvironment(
        networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
    private let cellularEnv = PlaybackEnvironment(
        networkClass: .cellular, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
    private let constrainedEnv = PlaybackEnvironment(
        networkClass: .constrained, isLowPowerModeEnabled: false, isThermallyConstrained: false,
        thermalPressure: .nominal)
    private let lowPowerWifiEnv = PlaybackEnvironment(
        networkClass: .wifi, isLowPowerModeEnabled: true, isThermallyConstrained: false, thermalPressure: .nominal)

    func testEffectiveDeadlineScalesWithPlaybackRateAndZeroesDuringStartupOrSeek() {
        let startup = HLSPlaybackTransferSnapshot(
            bufferAheadSeconds: 12, playbackRate: 1.0, isSeeking: false, isStartupPending: true, updatedAt: 0)
        XCTAssertEqual(startup.effectiveDeadlineSeconds, 0)

        let seeking = HLSPlaybackTransferSnapshot(
            bufferAheadSeconds: 12, playbackRate: 1.0, isSeeking: true, isStartupPending: false, updatedAt: 0)
        XCTAssertEqual(seeking.effectiveDeadlineSeconds, 0)

        let normal1x = HLSPlaybackTransferSnapshot(
            bufferAheadSeconds: 10, playbackRate: 1.0, isSeeking: false, isStartupPending: false, updatedAt: 0)
        XCTAssertEqual(normal1x.effectiveDeadlineSeconds, 10.0, accuracy: 0.001)

        let fast2x = HLSPlaybackTransferSnapshot(
            bufferAheadSeconds: 10, playbackRate: 2.0, isSeeking: false, isStartupPending: false, updatedAt: 0)
        XCTAssertEqual(fast2x.effectiveDeadlineSeconds, 5.0, accuracy: 0.001)
    }

    func testSteadyStateHedgeStaysSilentWhenBufferIsHealthyAndActivatesOnSeekOrLowBuffer() {
        let meter = HLSTransferPaceMeter()
        let healthy = HLSPlaybackTransferSnapshot(
            bufferAheadSeconds: 18, playbackRate: 1.0, isSeeking: false, isStartupPending: false, updatedAt: 0)
        XCTAssertFalse(
            meter.shouldTriggerSteadyStateHedge(
                snapshot: healthy, sourceURLCount: 3, environment: wifiEnv, isAudio: false))
        XCTAssertFalse(
            meter.shouldTriggerSteadyStateHedge(
                snapshot: healthy, sourceURLCount: 3, environment: cellularEnv, isAudio: false))

        // 10 s buffered at 2x speed => 5 s effective deadline => activates Wi-Fi video hedge, keeps cellular silent.
        let fastRateTightBuffer = HLSPlaybackTransferSnapshot(
            bufferAheadSeconds: 10, playbackRate: 2.0, isSeeking: false, isStartupPending: false, updatedAt: 0)
        XCTAssertTrue(
            meter.shouldTriggerSteadyStateHedge(
                snapshot: fastRateTightBuffer, sourceURLCount: 2, environment: wifiEnv, isAudio: false))
        XCTAssertFalse(
            meter.shouldTriggerSteadyStateHedge(
                snapshot: fastRateTightBuffer, sourceURLCount: 2, environment: cellularEnv, isAudio: false))

        // Cellular triggers only when buffer gets genuinely tight (<= 3.5 s for video, <= 4.5 s for audio).
        let cellularTight = HLSPlaybackTransferSnapshot(
            bufferAheadSeconds: 3.0, playbackRate: 1.0, isSeeking: false, isStartupPending: false, updatedAt: 0)
        XCTAssertTrue(
            meter.shouldTriggerSteadyStateHedge(
                snapshot: cellularTight, sourceURLCount: 2, environment: cellularEnv, isAudio: false))

        // Audio enjoys a wider 8 s Wi-Fi protection window so video bursts don't cause audio silence.
        let audioWarning = HLSPlaybackTransferSnapshot(
            bufferAheadSeconds: 7.5, playbackRate: 1.0, isSeeking: false, isStartupPending: false, updatedAt: 0)
        XCTAssertTrue(
            meter.shouldTriggerSteadyStateHedge(
                snapshot: audioWarning, sourceURLCount: 2, environment: wifiEnv, isAudio: true))
        XCTAssertFalse(
            meter.shouldTriggerSteadyStateHedge(
                snapshot: audioWarning, sourceURLCount: 2, environment: wifiEnv, isAudio: false))

        // Startup enables delayed hedging on healthy Wi-Fi and normal cellular,
        // while staying strictly off on constrained, Low Power Mode, or single-source streams.
        let lowPowerCellularEnv = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: true, isThermallyConstrained: false,
            thermalPressure: .nominal)
        XCTAssertTrue(
            meter.shouldTriggerSteadyStateHedge(
                snapshot: .startupDefault, sourceURLCount: 2, environment: wifiEnv, isAudio: false))
        XCTAssertTrue(
            meter.shouldTriggerSteadyStateHedge(
                snapshot: .startupDefault, sourceURLCount: 2, environment: cellularEnv, isAudio: false))
        XCTAssertFalse(
            meter.shouldTriggerSteadyStateHedge(
                snapshot: .startupDefault, sourceURLCount: 2, environment: constrainedEnv, isAudio: false))
        XCTAssertFalse(
            meter.shouldTriggerSteadyStateHedge(
                snapshot: .startupDefault, sourceURLCount: 2, environment: lowPowerWifiEnv, isAudio: false))
        XCTAssertFalse(
            meter.shouldTriggerSteadyStateHedge(
                snapshot: .startupDefault, sourceURLCount: 2, environment: lowPowerCellularEnv, isAudio: false))

        // Seeking activates hedge on Wi-Fi and Cellular, but stays off on constrained or Low Power Mode.
        let seeking = HLSPlaybackTransferSnapshot(
            bufferAheadSeconds: 15, playbackRate: 1.0, isSeeking: true, isStartupPending: false, updatedAt: 0)
        XCTAssertTrue(
            meter.shouldTriggerSteadyStateHedge(
                snapshot: seeking, sourceURLCount: 2, environment: wifiEnv, isAudio: false))
        XCTAssertTrue(
            meter.shouldTriggerSteadyStateHedge(
                snapshot: seeking, sourceURLCount: 2, environment: cellularEnv, isAudio: false))
        XCTAssertFalse(
            meter.shouldTriggerSteadyStateHedge(
                snapshot: seeking, sourceURLCount: 2, environment: constrainedEnv, isAudio: false))
        XCTAssertFalse(
            meter.shouldTriggerSteadyStateHedge(
                snapshot: seeking, sourceURLCount: 2, environment: lowPowerWifiEnv, isAudio: false))
        XCTAssertFalse(
            meter.shouldTriggerSteadyStateHedge(
                snapshot: seeking, sourceURLCount: 1, environment: wifiEnv, isAudio: false))
    }

    func testTransferPaceMeterIgnoresShortTailsAdaptsHedgeDelayAndEvaluatesSlowdown() {
        let meter = HLSTransferPaceMeter()
        // Samples below 48 KiB must be ignored so short rescue tails don't skew throughput.
        meter.recordTransfer(bytes: 16 * 1024, elapsedMilliseconds: 900)
        XCTAssertEqual(meter.snapshot().sampleCount, 0)

        // Record a fast 512 KiB segment in 200 ms (~2.56 MB/s).
        meter.recordTransfer(bytes: 512 * 1024, elapsedMilliseconds: 200)
        XCTAssertEqual(meter.snapshot().sampleCount, 1)
        XCTAssertEqual(meter.snapshot().connectionBytesPerSecond, Double(512 * 1024) / 0.2, accuracy: 100)

        let startupSnap = HLSPlaybackTransferSnapshot.startupDefault
        let wifiAdaptive = meter.adaptiveHedgeDelayNanoseconds(
            baseDelayNanoseconds: 420_000_000, environment: wifiEnv, snapshot: startupSnap)
        // 1.5 * 200ms = 300ms, tighter than fixed 420ms!
        XCTAssertEqual(wifiAdaptive, 300_000_000)

        // With the tighter Build 1059 Wi-Fi startup base (260ms), fast 100ms transfers drop down to the 150ms floor.
        let fastMeter = HLSTransferPaceMeter()
        fastMeter.recordTransfer(bytes: 512 * 1024, elapsedMilliseconds: 60)
        let fastWifiAdaptive = fastMeter.adaptiveHedgeDelayNanoseconds(
            baseDelayNanoseconds: 260_000_000, environment: wifiEnv, snapshot: startupSnap)
        XCTAssertEqual(fastWifiAdaptive, 150_000_000)

        // Normal cellular startup honors the 220ms startup hedge base while low-power/steady-state keeps 520ms.
        let cellAdaptive = meter.adaptiveHedgeDelayNanoseconds(
            baseDelayNanoseconds: 520_000_000, environment: cellularEnv, snapshot: startupSnap)
        XCTAssertEqual(cellAdaptive, 520_000_000)
        let cellStartup220 = meter.adaptiveHedgeDelayNanoseconds(
            baseDelayNanoseconds: 220_000_000, environment: cellularEnv, snapshot: startupSnap)
        XCTAssertEqual(cellStartup220, 220_000_000)
        let lowPowerCellularEnv = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: true, isThermallyConstrained: false,
            thermalPressure: .nominal)
        XCTAssertEqual(
            meter.adaptiveHedgeDelayNanoseconds(
                baseDelayNanoseconds: 220_000_000, environment: lowPowerCellularEnv, snapshot: startupSnap),
            520_000_000)
        let steadySnapForCell = HLSPlaybackTransferSnapshot(
            bufferAheadSeconds: 3.0, playbackRate: 1.0, isSeeking: false, isStartupPending: false, updatedAt: 0)
        XCTAssertEqual(
            meter.adaptiveHedgeDelayNanoseconds(
                baseDelayNanoseconds: 220_000_000, environment: cellularEnv, snapshot: steadySnapForCell),
            520_000_000)

        // Healthy buffer (20s) must NOT trigger mid-stream slowdown switch if projected to finish in 6s.
        let healthySnap = HLSPlaybackTransferSnapshot(
            bufferAheadSeconds: 20, playbackRate: 1.0, isSeeking: false, isStartupPending: false, updatedAt: 0)
        XCTAssertFalse(
            meter.shouldSwitchForMidStreamSlowdown(
                receivedBytes: 256 * 1024, totalBytes: 2 * 1024 * 1024, elapsedSeconds: 1.0,
                snapshot: healthySnap, hasAlternateSource: true, environment: wifiEnv))

        // Tight buffer (3s) + slow 200 KB/s trickle (< 45% of 2.56 MB/s) projected to take ~9s => switch!
        let tightSnap = HLSPlaybackTransferSnapshot(
            bufferAheadSeconds: 3.0, playbackRate: 1.0, isSeeking: false, isStartupPending: false, updatedAt: 0)
        XCTAssertTrue(
            meter.shouldSwitchForMidStreamSlowdown(
                receivedBytes: 200 * 1024, totalBytes: 2 * 1024 * 1024, elapsedSeconds: 1.0,
                snapshot: tightSnap, hasAlternateSource: true, environment: wifiEnv))
        // Tiny remaining tail (< 64 KiB) never switches proactively.
        XCTAssertFalse(
            meter.shouldSwitchForMidStreamSlowdown(
                receivedBytes: 2 * 1024 * 1024 - 32 * 1024, totalBytes: 2 * 1024 * 1024, elapsedSeconds: 2.0,
                snapshot: tightSnap, hasAlternateSource: true, environment: wifiEnv))
    }

    func testBuild1062StartupFailoverAndParallelChunkSplit() {
        let meter = HLSTransferPaceMeter()
        let startupSnap = HLSPlaybackTransferSnapshot.startupDefault

        // Urgent startup stall window uses 0.85s on Wi-Fi with alternate CDN (2.0s single-source),
        // and 1.35s on normal cellular (2.8s single-source), while post-startup seeks keep 1.5s / 2.2s.
        XCTAssertEqual(
            meter.midStreamStallTimeoutSeconds(
                rangeLength: 1_536 * 1024, hasAlternateSource: true,
                snapshot: startupSnap, environment: wifiEnv),
            0.85, accuracy: 0.001)
        XCTAssertEqual(
            meter.midStreamStallTimeoutSeconds(
                rangeLength: 1_536 * 1024, hasAlternateSource: false,
                snapshot: startupSnap, environment: wifiEnv),
            2.0, accuracy: 0.001)
        XCTAssertEqual(
            meter.midStreamStallTimeoutSeconds(
                rangeLength: 1_536 * 1024, hasAlternateSource: true,
                snapshot: startupSnap, environment: cellularEnv),
            1.35, accuracy: 0.001)
        XCTAssertEqual(
            meter.midStreamStallTimeoutSeconds(
                rangeLength: 1_536 * 1024, hasAlternateSource: false,
                snapshot: startupSnap, environment: cellularEnv),
            2.8, accuracy: 0.001)
        let seekSnap = HLSPlaybackTransferSnapshot(
            bufferAheadSeconds: 4.0, playbackRate: 1.0, isSeeking: true, isStartupPending: false, updatedAt: 0)
        XCTAssertEqual(
            meter.midStreamStallTimeoutSeconds(
                rangeLength: 1_536 * 1024, hasAlternateSource: true,
                snapshot: seekSnap, environment: wifiEnv),
            1.5, accuracy: 0.001)
        XCTAssertEqual(
            meter.midStreamStallTimeoutSeconds(
                rangeLength: 1_536 * 1024, hasAlternateSource: true,
                snapshot: seekSnap, environment: cellularEnv),
            2.2, accuracy: 0.001)

        // Without a proven fast Wi-Fi baseline, don't prematurely abort below 1.0s on high-RTT/slow links.
        XCTAssertFalse(
            meter.shouldSwitchForMidStreamSlowdown(
                receivedBytes: 90 * 1024, totalBytes: 2 * 1024 * 1024, elapsedSeconds: 0.5,
                snapshot: startupSnap, hasAlternateSource: true, environment: wifiEnv))
        XCTAssertFalse(
            meter.shouldSwitchForMidStreamSlowdown(
                receivedBytes: 90 * 1024, totalBytes: 2 * 1024 * 1024, elapsedSeconds: 0.9,
                snapshot: startupSnap, hasAlternateSource: true, environment: wifiEnv))
        XCTAssertTrue(
            meter.shouldSwitchForMidStreamSlowdown(
                receivedBytes: 90 * 1024, totalBytes: 2 * 1024 * 1024, elapsedSeconds: 1.05,
                snapshot: startupSnap, hasAlternateSource: true, environment: wifiEnv))

        // On cellular, wait at least 1.5s before switching a trickling stream so initial ramp-up can stabilize.
        XCTAssertFalse(
            meter.shouldSwitchForMidStreamSlowdown(
                receivedBytes: 90 * 1024, totalBytes: 2 * 1024 * 1024, elapsedSeconds: 1.2,
                snapshot: startupSnap, hasAlternateSource: true, environment: cellularEnv))
        XCTAssertTrue(
            meter.shouldSwitchForMidStreamSlowdown(
                receivedBytes: 90 * 1024, totalBytes: 2 * 1024 * 1024, elapsedSeconds: 1.6,
                snapshot: startupSnap, hasAlternateSource: true, environment: cellularEnv))

        // Once Wi-Fi has a fast baseline (>= 1.5 MB/s), switch outlier slow mirrors at >= 0.45s.
        let fastMeter = HLSTransferPaceMeter()
        fastMeter.recordTransfer(bytes: 512 * 1024, elapsedMilliseconds: 200) // ~2.56 MB/s
        XCTAssertTrue(
            fastMeter.shouldSwitchForMidStreamSlowdown(
                receivedBytes: 90 * 1024, totalBytes: 2 * 1024 * 1024, elapsedSeconds: 0.5,
                snapshot: startupSnap, hasAlternateSource: true, environment: wifiEnv))
        XCTAssertFalse(
            fastMeter.shouldSwitchForMidStreamSlowdown(
                receivedBytes: 90 * 1024, totalBytes: 2 * 1024 * 1024, elapsedSeconds: 0.4,
                snapshot: startupSnap, hasAlternateSource: true, environment: wifiEnv))

        // Even without a prior speed baseline, a throttled CDN trickling a large startup segment
        // (~400 KB/s on a 3 MiB segment => >6s remaining) must switch once past minimumElapsed.
        XCTAssertTrue(
            meter.shouldSwitchForMidStreamSlowdown(
                receivedBytes: 420 * 1024, totalBytes: 3 * 1024 * 1024, elapsedSeconds: 1.05,
                snapshot: startupSnap, hasAlternateSource: true, environment: wifiEnv))
        // A healthy fast startup transfer (~1.6 MB/s, <1.5s remaining) must NOT switch needlessly.
        XCTAssertFalse(
            meter.shouldSwitchForMidStreamSlowdown(
                receivedBytes: 1_600 * 1024, totalBytes: 3 * 1024 * 1024, elapsedSeconds: 1.05,
                snapshot: startupSnap, hasAlternateSource: true, environment: wifiEnv))
        // Cellular startup throttling (~450 KB/s on 3 MiB => ~5.5s remaining) switches past 1.5s.
        XCTAssertTrue(
            meter.shouldSwitchForMidStreamSlowdown(
                receivedBytes: 680 * 1024, totalBytes: 3 * 1024 * 1024, elapsedSeconds: 1.55,
                snapshot: startupSnap, hasAlternateSource: true, environment: cellularEnv))

        // Cold-start 1.5 MiB segment splits with a 128 KiB urgent head piece across multi-CDN Wi-Fi.
        let oneAndHalfMiB = HTTPByteRange(start: 0, endInclusive: 1_536 * 1024 - 1)
        let startupPlan = HLSParallelChunkPolicy.plan(
            range: oneAndHalfMiB, sourceURLCount: 2, trackBitrateBps: 4_000_000,
            paceState: meter.snapshot(), snapshot: startupSnap, environment: wifiEnv, isAudio: false)
        XCTAssertNotNil(startupPlan)
        XCTAssertEqual(startupPlan?.pieces.first?.length, 128 * 1024)

        // Steady-state keeps the 3 MiB threshold so unthrottled playback doesn't over-split.
        let steadySnap = HLSPlaybackTransferSnapshot(
            bufferAheadSeconds: 4.0, playbackRate: 1.0, isSeeking: false, isStartupPending: false, updatedAt: 0)
        XCTAssertNil(
            HLSParallelChunkPolicy.plan(
                range: oneAndHalfMiB, sourceURLCount: 2, trackBitrateBps: 4_000_000,
                paceState: meter.snapshot(), snapshot: steadySnap, environment: wifiEnv, isAudio: false))
    }

    func testPrioritySchedulerPreemptsPrefetchProtectsAudioLaneAndCleansUpCancelledWaiters() async throws {
        // Total 2, prefetch cap 1, reserved audio 1 => non-audio max 1 (strictly deterministic grant order!).
        let scheduler = HLSRequestPriorityScheduler(
            configuration: .init(maxTotalConcurrency: 2, maxPrefetchConcurrency: 1, reservedAudioSlots: 1))

        let releaseHold = AsyncGate()
        let video1Started = AsyncGate()

        // Saturate the single non-audio slot with an urgent video task.
        let v1 = Task {
            try await scheduler.withPermit(priority: .urgent, isAudio: false, deadlineSeconds: 5) {
                video1Started.open()
                await releaseHold.wait()
            }
        }
        await video1Started.wait()

        // Audio urgent task MUST still acquire immediately via reservedAudioSlots!
        let audioRan = OSAllocatedUnfairLock(initialState: false)
        try await scheduler.withPermit(priority: .urgent, isAudio: true, deadlineSeconds: 2) {
            audioRan.withLock { $0 = true }
        }
        XCTAssertTrue(audioRan.withLock { $0 })

        // Enqueue mixed-priority waiters while the single non-audio slot is held.
        let order = OSAllocatedUnfairLock(initialState: [String]())
        let prefetchTask = Task {
            try await scheduler.withPermit(priority: .prefetch, isAudio: false, deadlineSeconds: .infinity) {
                order.withLock { $0.append("prefetch") }
            }
        }
        try await Task.sleep(for: .milliseconds(25))
        let urgentLate = Task {
            try await scheduler.withPermit(priority: .urgent, isAudio: false, deadlineSeconds: 8) {
                order.withLock { $0.append("urgent-8s") }
            }
        }
        try await Task.sleep(for: .milliseconds(25))
        let urgentSoon = Task {
            try await scheduler.withPermit(priority: .urgent, isAudio: false, deadlineSeconds: 1) {
                order.withLock { $0.append("urgent-1s") }
            }
        }
        try await Task.sleep(for: .milliseconds(25))
        let cancelledTask = Task {
            try await scheduler.withPermit(priority: .prefetch, isAudio: false, deadlineSeconds: .infinity) {
                order.withLock { $0.append("cancelled") }
            }
        }
        try await Task.sleep(for: .milliseconds(25))
        cancelledTask.cancel()
        do {
            try await cancelledTask.value
            XCTFail("Expected cancelled waiter to throw CancellationError")
        } catch is CancellationError {
            // Expected
        }

        // Critical task preempts everything (uses the free total slot immediately!).
        try await scheduler.withPermit(priority: .critical, isAudio: false, deadlineSeconds: 0) {
            order.withLock { $0.append("critical") }
        }

        // Release the single video holder; remaining non-audio waiters drain strictly one-by-one in priority order.
        releaseHold.open()
        _ = try await (v1.value, urgentSoon.value, urgentLate.value, prefetchTask.value)

        let recordedOrder = order.withLock { $0 }
        XCTAssertEqual(recordedOrder, ["critical", "urgent-1s", "urgent-8s", "prefetch"])

        let metrics = scheduler.metricsSnapshot()
        XCTAssertEqual(metrics.activeTotal, 0)
        XCTAssertEqual(metrics.activePrefetch, 0)
        XCTAssertEqual(metrics.activeAudio, 0)
        XCTAssertEqual(metrics.queuedCount, 0)
    }

    func testStreamResilientResumesMidStreamTCPDropOntoAlternateCDNByteForByte() async throws {
        let totalLength = 192 * 1024
        let payload = makeDeterministicPayload(length: totalLength)
        let range = HTTPByteRange(start: 0, endInclusive: Int64(totalLength - 1))
        let cdnA = URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/seg.m4s")!
        let cdnB = URL(string: "https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/seg.m4s")!

        let transport = ScriptedRangeTransport(fullPayload: payload) { request, attempt in
            let reqRange = Self.parseRequestRange(request)
            if attempt == 0 {
                XCTAssertEqual(request.url, cdnA)
                XCTAssertEqual(reqRange, range)
                // Send 80 KiB (two 32 KiB flushes + 16 KiB buffered prefix), then drop TCP connection!
                return .chunks(
                    [
                        Data(payload[0..<(32 * 1024)]),
                        Data(payload[(32 * 1024)..<(64 * 1024)]),
                        Data(payload[(64 * 1024)..<(80 * 1024)]),
                    ],
                    terminalError: URLError(.networkConnectionLost))
            } else {
                XCTAssertEqual(request.url, cdnB)
                XCTAssertEqual(reqRange.start, 80 * 1024)
                XCTAssertEqual(reqRange.endInclusive, Int64(totalLength - 1))
                return .chunks([Data(payload[(80 * 1024)..<totalLength])], terminalError: nil)
            }
        }

        let header = Data("HTTP/1.1 200 OK\r\nContent-Length: \(totalLength)\r\n\r\n".utf8)
        let sink = RecordingRangeSink()
        let meter = HLSTransferPaceMeter()

        let result = try await HLSRemoteRangeStreamer.streamResilient(
            range: range, from: cdnA, fallbackURLs: [cdnB], headers: [:], responseHeader: header,
            sink: sink, cacheLimit: 4 * 1024 * 1024, startupChunkSize: 32 * 1024,
            closesConnection: false, transferSnapshot: .startupDefault, environment: wifiEnv,
            paceMeter: meter, transport: transport, stallCheckIntervalNanoseconds: 25_000_000)

        XCTAssertEqual(result.resumedCount, 1)
        XCTAssertEqual(result.finalSourceURL, cdnB)
        XCTAssertEqual(result.stalledURLs, [cdnA])
        XCTAssertEqual(result.bytesReceived, totalLength)
        XCTAssertTrue(result.keptConnectionAlive)

        let written = sink.collectedData()
        XCTAssertEqual(written.prefix(header.count), header)
        XCTAssertEqual(Data(written.dropFirst(header.count)), payload)

        let cachedData = try XCTUnwrap(result.cachePayload?.loadData())
        XCTAssertEqual(cachedData, payload)
        result.cachePayload?.cleanup()
        XCTAssertEqual(transport.recordedRanges.count, 2)
    }

    func testStreamResilientRescuesSilentMidStreamStallViaWatchdog() async throws {
        let totalLength = 128 * 1024
        let payload = makeDeterministicPayload(length: totalLength)
        let range = HTTPByteRange(start: 0, endInclusive: Int64(totalLength - 1))
        let cdnA = URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/stall.m4s")!
        let cdnB = URL(string: "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/stall.m4s")!

        let transport = ScriptedRangeTransport(fullPayload: payload) { request, attempt in
            let reqRange = Self.parseRequestRange(request)
            if attempt == 0 {
                XCTAssertEqual(request.url, cdnA)
                // Deliver 48 KiB then hang silently until cancelled by watchdog.
                return .stallAfter([Data(payload[0..<(48 * 1024)])])
            } else {
                XCTAssertEqual(request.url, cdnB)
                XCTAssertEqual(reqRange.start, 48 * 1024)
                return .chunks([Data(payload[(48 * 1024)..<totalLength])], terminalError: nil)
            }
        }

        let header = Data("HTTP/1.1 200 OK\r\nContent-Length: \(totalLength)\r\n\r\n".utf8)
        let sink = RecordingRangeSink()

        let result = try await HLSRemoteRangeStreamer.streamResilient(
            range: range, from: cdnA, fallbackURLs: [cdnB], headers: [:], responseHeader: header,
            sink: sink, cacheLimit: 4 * 1024 * 1024, startupChunkSize: 32 * 1024,
            closesConnection: false, transferSnapshot: .startupDefault, environment: wifiEnv,
            paceMeter: HLSTransferPaceMeter(), transport: transport,
            stallCheckIntervalNanoseconds: 20_000_000, stallTimeoutOverrideSeconds: 0.12)

        XCTAssertEqual(result.resumedCount, 1)
        XCTAssertEqual(result.finalSourceURL, cdnB)
        XCTAssertEqual(result.stalledURLs, [cdnA])
        XCTAssertEqual(Data(sink.collectedData().dropFirst(header.count)), payload)
        XCTAssertEqual(try result.cachePayload?.loadData(), payload)
        result.cachePayload?.cleanup()
    }

    func testStreamResilientResumesPrematureTruncatedEOFOnSingleSource() async throws {
        let totalLength = 128 * 1024
        let payload = makeDeterministicPayload(length: totalLength)
        let range = HTTPByteRange(start: 1024, endInclusive: Int64(1024 + totalLength - 1))
        let cdnA = URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/eof.m4s")!

        let transport = ScriptedRangeTransport(fullPayload: payload, baseOffset: 1024) { request, attempt in
            let reqRange = Self.parseRequestRange(request)
            XCTAssertEqual(request.url, cdnA)
            if attempt == 0 {
                XCTAssertEqual(reqRange, range)
                // Premature clean EOF after 64 KiB!
                return .chunks([Data(payload[0..<(64 * 1024)])], terminalError: nil)
            } else {
                XCTAssertEqual(reqRange.start, 1024 + 64 * 1024)
                XCTAssertEqual(reqRange.endInclusive, range.endInclusive)
                return .chunks([Data(payload[(64 * 1024)..<totalLength])], terminalError: nil)
            }
        }

        let header = Data("HTTP/1.1 200 OK\r\nContent-Length: \(totalLength)\r\n\r\n".utf8)
        let sink = RecordingRangeSink()

        let result = try await HLSRemoteRangeStreamer.streamResilient(
            range: range, from: cdnA, fallbackURLs: [], headers: [:], responseHeader: header,
            sink: sink, cacheLimit: 4 * 1024 * 1024, startupChunkSize: 32 * 1024,
            closesConnection: false, transferSnapshot: .startupDefault, environment: wifiEnv,
            paceMeter: HLSTransferPaceMeter(), transport: transport, stallCheckIntervalNanoseconds: 25_000_000)

        XCTAssertEqual(result.resumedCount, 1)
        XCTAssertEqual(result.finalSourceURL, cdnA)
        XCTAssertEqual(Data(sink.collectedData().dropFirst(header.count)), payload)
        XCTAssertEqual(try result.cachePayload?.loadData(), payload)
        result.cachePayload?.cleanup()
    }

    func testStreamResilientAbortsImmediatelyWhenLocalSinkDisconnects() async {
        let totalLength = 128 * 1024
        let payload = makeDeterministicPayload(length: totalLength)
        let range = HTTPByteRange(start: 0, endInclusive: Int64(totalLength - 1))
        let cdnA = URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/localclose.m4s")!
        let cdnB = URL(string: "https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/localclose.m4s")!

        let transport = ScriptedRangeTransport(fullPayload: payload) { _, _ in
            .chunks(
                [
                    Data(payload[0..<(32 * 1024)]),
                    Data(payload[(32 * 1024)..<(64 * 1024)]),
                    Data(payload[(64 * 1024)..<totalLength]),
                ],
                terminalError: nil)
        }

        let header = Data("HTTP/1.1 200 OK\r\nContent-Length: \(totalLength)\r\n\r\n".utf8)
        let failingSink = RecordingRangeSink(failAfterWrites: 2)

        do {
            _ = try await HLSRemoteRangeStreamer.streamResilient(
                range: range, from: cdnA, fallbackURLs: [cdnB], headers: [:], responseHeader: header,
                sink: failingSink, cacheLimit: 4 * 1024 * 1024, startupChunkSize: 32 * 1024,
                closesConnection: false, transferSnapshot: .startupDefault, environment: wifiEnv,
                paceMeter: HLSTransferPaceMeter(), transport: transport, stallCheckIntervalNanoseconds: 25_000_000)
            XCTFail("Expected streamResilient to throw when local sink disconnects")
        } catch let streamError as HLSRangeStreamError {
            XCTAssertFalse(streamError.isRetryable)
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }

        // Must NOT waste any upstream resume request when the local AVPlayer connection closed.
        XCTAssertEqual(transport.recordedRanges.count, 1)
        XCTAssertTrue(failingSink.wasClosed)
    }

    func testParallelChunkPolicyStaysSingleStreamOnHealthyFastNetworkAndActivatesWhenThrottledOr4K() {
        let range2MB = HTTPByteRange(start: 0, endInclusive: 2 * 1024 * 1024 - 1)
        let range4MB = HTTPByteRange(start: 0, endInclusive: 4 * 1024 * 1024 - 1)
        let smallRange = HTTPByteRange(start: 0, endInclusive: 512 * 1024 - 1)

        let healthySnap = HLSPlaybackTransferSnapshot(
            bufferAheadSeconds: 18, playbackRate: 1.0, isSeeking: false, isStartupPending: false, updatedAt: 0)
        let startupSnap = HLSPlaybackTransferSnapshot.startupDefault
        let fastPace = HLSTransferPaceMeter.State(
            connectionBytesPerSecond: 12 * 1024 * 1024, recentTransferMilliseconds: 180, sampleCount: 5)
        let slowPace = HLSTransferPaceMeter.State(
            connectionBytesPerSecond: 1_100_000, recentTransferMilliseconds: 1200, sampleCount: 4)
        let cellularSlowPace = HLSTransferPaceMeter.State(
            connectionBytesPerSecond: 650_000, recentTransferMilliseconds: 1800, sampleCount: 4)

        // Audio and small ranges never split.
        XCTAssertNil(
            HLSParallelChunkPolicy.plan(
                range: range4MB, sourceURLCount: 3, trackBitrateBps: 12_000_000, paceState: slowPace,
                snapshot: startupSnap, environment: wifiEnv, isAudio: true))
        XCTAssertNil(
            HLSParallelChunkPolicy.plan(
                range: smallRange, sourceURLCount: 3, trackBitrateBps: 12_000_000, paceState: slowPace,
                snapshot: startupSnap, environment: wifiEnv, isAudio: false))

        // Fast domestic Wi-Fi stays single-stream (zero extra connection overhead).
        XCTAssertNil(
            HLSParallelChunkPolicy.plan(
                range: range4MB, sourceURLCount: 3, trackBitrateBps: 12_000_000, paceState: fastPace,
                snapshot: healthySnap, environment: wifiEnv, isAudio: false))

        // Throttled Wi-Fi activates 2-3 contiguous head-first pieces.
        let throttledPlan = HLSParallelChunkPolicy.plan(
            range: range2MB, sourceURLCount: 3, trackBitrateBps: 12_000_000, paceState: slowPace,
            snapshot: startupSnap, environment: wifiEnv, isAudio: false)
        XCTAssertNotNil(throttledPlan)
        if let plan = throttledPlan {
            XCTAssertEqual(plan.maxConcurrency, 3)
            XCTAssertEqual(plan.pieces.first?.length, HLSParallelChunkPolicy.urgentHeadPieceBytes)
            XCTAssertEqual(plan.pieces.first?.start, range2MB.start)
            XCTAssertEqual(plan.pieces.last?.endInclusive, range2MB.endInclusive)
            for idx in 1..<plan.pieces.count {
                XCTAssertEqual(plan.pieces[idx].start, plan.pieces[idx - 1].endInclusive + 1)
            }
        }

        // Large 4K segment on multi-CDN during startup activates even before pace is measured.
        let unmeasured4KPlan = HLSParallelChunkPolicy.plan(
            range: range4MB, sourceURLCount: 2, trackBitrateBps: 16_000_000, paceState: .init(),
            snapshot: startupSnap, environment: wifiEnv, isAudio: false)
        XCTAssertNotNil(unmeasured4KPlan)
        XCTAssertEqual(unmeasured4KPlan?.maxConcurrency, 2)

        // Cellular stays single-stream unless severely throttled below bitrate, then caps at 2.
        XCTAssertNil(
            HLSParallelChunkPolicy.plan(
                range: range4MB, sourceURLCount: 3, trackBitrateBps: 8_000_000, paceState: fastPace,
                snapshot: startupSnap, environment: cellularEnv, isAudio: false))
        let cellularPlan = HLSParallelChunkPolicy.plan(
            range: range2MB, sourceURLCount: 3, trackBitrateBps: 8_000_000, paceState: cellularSlowPace,
            snapshot: healthySnap, environment: cellularEnv, isAudio: false)
        XCTAssertEqual(cellularPlan?.maxConcurrency, 2)

        // Low power & constrained networks never split.
        XCTAssertNil(
            HLSParallelChunkPolicy.plan(
                range: range4MB, sourceURLCount: 3, trackBitrateBps: 12_000_000, paceState: slowPace,
                snapshot: startupSnap, environment: lowPowerWifiEnv, isAudio: false))
        XCTAssertNil(
            HLSParallelChunkPolicy.plan(
                range: range4MB, sourceURLCount: 3, trackBitrateBps: 12_000_000, paceState: slowPace,
                snapshot: startupSnap, environment: constrainedEnv, isAudio: false))
    }

    func testStreamParallelDeliversOutOfOrderPiecesInExactOrderAndRetriesFailedPieceAcrossCDNs() async throws {
        let totalLength = 512 * 1024
        let payload = makeDeterministicPayload(length: totalLength)
        let range = HTTPByteRange(start: 0, endInclusive: Int64(totalLength - 1))
        let pieces: [HTTPByteRange] = [
            HTTPByteRange(start: 0, endInclusive: 128 * 1024 - 1),
            HTTPByteRange(start: 128 * 1024, endInclusive: 256 * 1024 - 1),
            HTTPByteRange(start: 256 * 1024, endInclusive: 384 * 1024 - 1),
            HTTPByteRange(start: 384 * 1024, endInclusive: 512 * 1024 - 1),
        ]
        let plan = HLSParallelChunkPlan(pieces: pieces, maxConcurrency: 3)
        let cdnA = URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/par.m4s")!
        let cdnB = URL(string: "https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/par.m4s")!
        let piece3FailedOnce = OSAllocatedUnfairLock(initialState: false)

        let transport = ScriptedRangeTransport(fullPayload: payload) { request, _ in
            let reqRange = Self.parseRequestRange(request)
            let start = Int(reqRange.start)
            let endExclusive = Int(reqRange.endInclusive) + 1
            let slice = Data(payload[start..<endExclusive])

            // Piece 0 arrives slower than Pieces 1 & 2 to force out-of-order completion.
            if start == 0 {
                return .delayedChunks([slice], delayMilliseconds: 45, terminalError: nil)
            }
            // Piece 3 fails on first attempt (CDN B) and succeeds on retry (CDN A).
            if start == 384 * 1024 {
                let firstFailure = piece3FailedOnce.withLock { failed -> Bool in
                    if !failed {
                        failed = true
                        return true
                    }
                    return false
                }
                if firstFailure {
                    return .chunks([], terminalError: URLError(.networkConnectionLost))
                }
            }
            return .chunks([slice], terminalError: nil)
        }

        let header = Data("HTTP/1.1 200 OK\r\nContent-Length: \(totalLength)\r\n\r\n".utf8)
        let sink = RecordingRangeSink()

        let result = try await HLSRemoteRangeStreamer.streamParallel(
            range: range, plan: plan, from: [cdnA, cdnB], headers: [:], responseHeader: header,
            sink: sink, cacheLimit: 4 * 1024 * 1024, closesConnection: false,
            transferSnapshot: .startupDefault, environment: wifiEnv, paceMeter: HLSTransferPaceMeter(),
            transport: transport, stallCheckIntervalNanoseconds: 25_000_000)

        XCTAssertEqual(result.bytesReceived, totalLength)
        XCTAssertEqual(result.resumedCount, 1)
        XCTAssertEqual(result.stalledURLs.count, 1)
        XCTAssertTrue(result.keptConnectionAlive)

        let written = sink.collectedData()
        XCTAssertEqual(written.prefix(header.count), header)
        XCTAssertEqual(Data(written.dropFirst(header.count)), payload)
        XCTAssertEqual(try result.cachePayload?.loadData(), payload)
        result.cachePayload?.cleanup()
    }

    func testStreamParallelCancellationDuringResponseDoesNotRetryAcrossCDNs() async throws {
        let totalLength = 256 * 1024
        let range = HTTPByteRange(start: 0, endInclusive: Int64(totalLength - 1))
        let pieces: [HTTPByteRange] = [
            HTTPByteRange(start: 0, endInclusive: 128 * 1024 - 1),
            HTTPByteRange(start: 128 * 1024, endInclusive: 256 * 1024 - 1),
        ]
        let plan = HLSParallelChunkPlan(pieces: pieces, maxConcurrency: 2)
        let cdnA = URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/cancel.m4s")!
        let cdnB = URL(string: "https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/cancel.m4s")!
        let transport = CancelledResponseRangeTransport()
        let header = Data("HTTP/1.1 200 OK\r\nContent-Length: \(totalLength)\r\n\r\n".utf8)
        let sink = RecordingRangeSink()

        do {
            _ = try await HLSRemoteRangeStreamer.streamParallel(
                range: range, plan: plan, from: [cdnA, cdnB], headers: [:], responseHeader: header,
                sink: sink, cacheLimit: 1024 * 1024, closesConnection: false,
                transferSnapshot: .startupDefault, environment: wifiEnv, paceMeter: HLSTransferPaceMeter(),
                transport: transport, stallCheckIntervalNanoseconds: 25_000_000)
            XCTFail("Cancelled parallel stream must throw CancellationError")
        } catch is CancellationError {
            // Expected.
        }
        XCTAssertLessThanOrEqual(
            transport.startCount, pieces.count,
            "Cancelled response must not retry across alternate CDNs (got \(transport.startCount) starts)")
    }

    func testStreamingFirstSegmentPrefetchPolicyBoundariesAndMutuallyExclusiveWithBufferedPrefetch() {
        let lowPowerCellEnv = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: true, isThermallyConstrained: false,
            thermalPressure: .nominal)
        let thermalWifiEnv = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: true,
            thermalPressure: .elevated)

        let at512K = HTTPByteRange(start: 1024, endInclusive: 1024 + 512 * 1024 - 1)
        let justOver512K = HTTPByteRange(start: 1024, endInclusive: 1024 + 512 * 1024)
        let at4M = HTTPByteRange(start: 1024, endInclusive: 1024 + 4 * 1024 * 1024 - 1)
        let at6M = HTTPByteRange(start: 1024, endInclusive: 1024 + 6 * 1024 * 1024 - 1)
        let over8M = HTTPByteRange(start: 1024, endInclusive: 1024 + 8 * 1024 * 1024)

        // Strictly mutually exclusive at the 512 KiB boundary.
        XCTAssertTrue(HLSStartupFirstSegmentPrefetchPolicy.shouldPrefetchFirstSegment(range: at512K, isVideo: true, environment: wifiEnv))
        XCTAssertFalse(HLSStartupStreamingPrefetchPolicy.shouldPrefetchStreamingFirstSegment(range: at512K, isVideo: true, environment: wifiEnv))
        XCTAssertFalse(HLSStartupFirstSegmentPrefetchPolicy.shouldPrefetchFirstSegment(range: justOver512K, isVideo: true, environment: wifiEnv))
        XCTAssertTrue(HLSStartupStreamingPrefetchPolicy.shouldPrefetchStreamingFirstSegment(range: justOver512K, isVideo: true, environment: wifiEnv))

        // Wi-Fi supports up to 8 MiB; normal cellular supports up to 4 MiB.
        XCTAssertTrue(HLSStartupStreamingPrefetchPolicy.shouldPrefetchStreamingFirstSegment(range: at6M, isVideo: true, environment: wifiEnv))
        XCTAssertFalse(HLSStartupStreamingPrefetchPolicy.shouldPrefetchStreamingFirstSegment(range: over8M, isVideo: true, environment: wifiEnv))
        XCTAssertTrue(HLSStartupStreamingPrefetchPolicy.shouldPrefetchStreamingFirstSegment(range: at4M, isVideo: true, environment: cellularEnv))
        XCTAssertFalse(HLSStartupStreamingPrefetchPolicy.shouldPrefetchStreamingFirstSegment(range: at6M, isVideo: true, environment: cellularEnv))

        // Disabled for audio, constrained, Low Power Mode, and thermal throttling.
        XCTAssertFalse(HLSStartupStreamingPrefetchPolicy.shouldPrefetchStreamingFirstSegment(range: justOver512K, isVideo: false, environment: wifiEnv))
        XCTAssertFalse(HLSStartupStreamingPrefetchPolicy.shouldPrefetchStreamingFirstSegment(range: justOver512K, isVideo: true, environment: constrainedEnv))
        XCTAssertFalse(HLSStartupStreamingPrefetchPolicy.shouldPrefetchStreamingFirstSegment(range: justOver512K, isVideo: true, environment: lowPowerWifiEnv))
        XCTAssertFalse(HLSStartupStreamingPrefetchPolicy.shouldPrefetchStreamingFirstSegment(range: justOver512K, isVideo: true, environment: lowPowerCellEnv))
        XCTAssertFalse(HLSStartupStreamingPrefetchPolicy.shouldPrefetchStreamingFirstSegment(range: justOver512K, isVideo: true, environment: thermalWifiEnv))
    }

    func testPrefetchedStreamHandoffDeliversBufferedPrefixAndTailWithSingleUpstreamRequest() async throws {
        let payload = makeDeterministicPayload(length: 768 * 1024)
        let range = HTTPByteRange(start: 4096, endInclusive: 4096 + Int64(payload.count) - 1)
        let primaryURL = URL(string: "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/12/34/seg0-video.m4s?deadline=111")!
        let mirrorSameMedia = URL(string: "https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/12/34/seg0-video.m4s?deadline=222")!

        let prefetchTransport = ScriptedRangeTransport(fullPayload: payload, baseOffset: range.start) { _, _ in
            let chunkSize = 128 * 1024
            var pieces: [Data] = []
            var offset = 0
            while offset < payload.count {
                let end = min(offset + chunkSize, payload.count)
                pieces.append(payload.subdata(in: offset..<end))
                offset = end
            }
            return .chunks(pieces, terminalError: nil)
        }
        let fallbackTransport = ScriptedRangeTransport(fullPayload: payload, baseOffset: range.start) { _, _ in
            .chunks([], terminalError: URLError(.cannotConnectToHost))
        }

        let slot = HLSStartupPrefetchedStreamSlot()
        let prefetch = HLSStartupPrefetchedStream(
            sourceURL: primaryURL, range: range, headers: ["Referer": "https://www.bilibili.com/"],
            unclaimedExpiryNanoseconds: 2_000_000_000, transport: prefetchTransport)
        slot.install(prefetch)

        // Allow early chunks to arrive and buffer before AVPlayer requests segment-0.m4s.
        try await Task.sleep(nanoseconds: 45_000_000)

        let claimed = try XCTUnwrap(slot.claim(range: range, canonicalURLs: [mirrorSameMedia]))
        XCTAssertTrue(claimed.isClaimed)
        XCTAssertFalse(claimed.isCancelled)
        XCTAssertNil(slot.claim(range: range, canonicalURLs: [primaryURL]))

        let header = Data("HTTP/1.1 200 OK\r\nContent-Length: \(payload.count)\r\n\r\n".utf8)
        let sink = RecordingRangeSink()
        let handoffTransport = HLSStartupPrefetchedLegTransport(
            initialStream: claimed.stream, fallbackTransport: fallbackTransport)
        let result = try await HLSRemoteRangeStreamer.streamResilient(
            range: range, from: claimed.sourceURL, fallbackURLs: [mirrorSameMedia],
            headers: ["Referer": "https://www.bilibili.com/"], responseHeader: header, sink: sink,
            cacheLimit: 2 * 1024 * 1024, startupChunkSize: 32 * 1024, closesConnection: false,
            transferSnapshot: .startupDefault, environment: wifiEnv, paceMeter: HLSTransferPaceMeter(),
            transport: handoffTransport, initialLegStartedAt: claimed.startedAt)

        let written = sink.collectedData()
        XCTAssertEqual(Data(written.prefix(header.count)), header)
        XCTAssertEqual(Data(written.dropFirst(header.count)), payload)
        XCTAssertEqual(try result.cachePayload?.loadData(), payload)
        XCTAssertEqual(result.resumedCount, 0)
        XCTAssertEqual(prefetchTransport.recordedRanges, ["bytes=\(range.start)-\(range.endInclusive)"])
        XCTAssertTrue(fallbackTransport.recordedRanges.isEmpty)
        result.cachePayload?.cleanup()
    }

    func testContinuationBufferClipsTailAndResumesAfterPartialRead() async throws {
        let sink = RecordingRangeSink()
        let range = HTTPByteRange(start: 30, endInclusive: 38)
        let cache = try XCTUnwrap(VideoRangeStreamCacheCollector(range: range, cacheLimit: 9))
        var first = HLSRemoteRangeStreamer.ContinuationBuffer(length: 9, chunkSize: 4)
        let chunks = AsyncThrowingStream<Data, Error> { source in
            source.yield(Data([1, 2, 3, 4]))
            source.yield(Data())
            source.yield(Data([5]))
            source.finish(throwing: URLError(.networkConnectionLost))
        }
        var observations: [Int] = []
        do {
            try await first.consume(chunks, sink: sink, cache: cache) { observations.append($0) }
            XCTFail("A transport loss must reach the resume policy")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .networkConnectionLost)
        }
        XCTAssertEqual(first.sentBytes, 4)
        XCTAssertEqual(first.receivedBytes, 5)
        try await first.flush(to: sink, cache: cache)
        let tail = try XCTUnwrap(HLSMidStreamResumePolicy.remainingRange(originalRange: range, sentBytes: first.sentBytes))
        XCTAssertEqual(tail, HTTPByteRange(start: 35, endInclusive: 38))
        var second = HLSRemoteRangeStreamer.ContinuationBuffer(length: tail.length, chunkSize: 8)
        let backup = AsyncThrowingStream<Data, Error> { source in
            source.yield(Data([6, 7, 8, 9, 10, 11]))
            source.finish()
        }
        try await second.consume(backup, sink: sink, cache: cache) { observations.append($0) }
        XCTAssertEqual(observations, [4, 1, 4])
        XCTAssertEqual(second.sentBytes, 4)
        XCTAssertEqual(sink.collectedData(), Data(1...9))
        XCTAssertEqual(try cache.finish()?.loadData(), sink.collectedData())
    }

    func testContinuationBufferRejectsFailedSinkAndCancellationBeforeFlush() async throws {
        let cache = try XCTUnwrap(VideoRangeStreamCacheCollector(
            range: HTTPByteRange(start: 0, endInclusive: 1), cacheLimit: 2))
        var leg = HLSRemoteRangeStreamer.ContinuationBuffer(length: 2, chunkSize: 4)
        let chunks = AsyncThrowingStream<Data, Error> { source in
            source.yield(Data([1, 2]))
            source.finish()
        }
        do {
            try await leg.consume(chunks, sink: RecordingRangeSink(failAfterWrites: 0), cache: cache) { _ in }
            XCTFail("Expected local write failure")
        } catch let error as HLSRangeLocalConnectionError {
            XCTAssertTrue(error.underlying is HLSRangeLocalConnectionFailure)
        }
        XCTAssertEqual(leg.sentBytes, 0)
        let sink = RecordingRangeSink()
        let cancelled = Task { [leg] in
            var buffer = leg
            withUnsafeCurrentTask { $0?.cancel() }
            try await buffer.flush(to: sink, cache: cache)
        }
        do {
            try await cancelled.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        XCTAssertTrue(sink.collectedData().isEmpty)
        XCTAssertEqual(try cache.finish()?.loadData(), Data())
    }

    func testPrefetchedStreamResumesMidStreamStallOntoAlternateCDNWithoutReFetchingPrefix() async throws {
        let payload = makeDeterministicPayload(length: 640 * 1024)
        let prefixLength = 256 * 1024
        let range = HTTPByteRange(start: 0, endInclusive: Int64(payload.count) - 1)
        let primaryURL = URL(string: "https://cdn-primary.example.test/video-seg0.m4s")!
        let backupURL = URL(string: "https://cdn-backup.example.test/video-seg0.m4s")!

        let prefetchTransport = ScriptedRangeTransport(fullPayload: payload) { _, _ in
            .stallAfter([payload.subdata(in: 0..<prefixLength)])
        }
        let fallbackTransport = ScriptedRangeTransport(fullPayload: payload) { request, _ in
            let reqRange = Self.parseRequestRange(request)
            let slice = payload.subdata(in: Int(reqRange.start)..<Int(reqRange.endInclusive + 1))
            return .chunks([slice], terminalError: nil)
        }

        let slot = HLSStartupPrefetchedStreamSlot()
        let prefetch = HLSStartupPrefetchedStream(
            sourceURL: primaryURL, range: range, headers: [:], unclaimedExpiryNanoseconds: 2_000_000_000,
            transport: prefetchTransport)
        slot.install(prefetch)
        try await Task.sleep(nanoseconds: 20_000_000)

        let claimed = try XCTUnwrap(slot.claim(range: range, canonicalURLs: [primaryURL, backupURL]))
        let header = Data("HTTP/1.1 200 OK\r\nContent-Length: \(payload.count)\r\n\r\n".utf8)
        let sink = RecordingRangeSink()
        let handoffTransport = HLSStartupPrefetchedLegTransport(
            initialStream: claimed.stream, fallbackTransport: fallbackTransport)
        let result = try await HLSRemoteRangeStreamer.streamResilient(
            range: range, from: claimed.sourceURL, fallbackURLs: [backupURL], headers: [:],
            responseHeader: header, sink: sink, cacheLimit: 2 * 1024 * 1024, startupChunkSize: 32 * 1024,
            closesConnection: false, transferSnapshot: .startupDefault, environment: wifiEnv,
            paceMeter: HLSTransferPaceMeter(), transport: handoffTransport,
            stallCheckIntervalNanoseconds: 30_000_000, stallTimeoutOverrideSeconds: 0.12,
            initialLegStartedAt: claimed.startedAt)

        let written = sink.collectedData()
        XCTAssertEqual(Data(written.dropFirst(header.count)), payload)
        XCTAssertEqual(try result.cachePayload?.loadData(), payload)
        XCTAssertEqual(result.resumedCount, 1)
        XCTAssertEqual(result.finalSourceURL, backupURL)
        XCTAssertEqual(result.stalledURLs, [primaryURL])
        XCTAssertEqual(fallbackTransport.recordedRanges, ["bytes=\(prefixLength)-\(payload.count - 1)"])
        result.cachePayload?.cleanup()
    }

    func testPrefetchedStreamSlotCancelsUnclaimedOnExpiryAndPreservesClaimedStream() async throws {
        let payload = makeDeterministicPayload(length: 600 * 1024)
        let range = HTTPByteRange(start: 0, endInclusive: Int64(payload.count) - 1)
        let url = URL(string: "https://cdn-expiry.example.test/video-seg0.m4s")!
        let transport = ScriptedRangeTransport(fullPayload: payload) { _, _ in
            .stallAfter([payload.subdata(in: 0..<64 * 1024)])
        }

        // 1. Unclaimed expiry cancels automatically.
        let expiringSlot = HLSStartupPrefetchedStreamSlot()
        let expiring = HLSStartupPrefetchedStream(
            sourceURL: url, range: range, headers: [:], unclaimedExpiryNanoseconds: 50_000_000, transport: transport)
        expiringSlot.install(expiring)
        try await Task.sleep(nanoseconds: 130_000_000)
        XCTAssertTrue(expiring.isCancelled)
        XCTAssertFalse(expiring.isClaimed)
        XCTAssertNil(expiringSlot.claim(range: range, canonicalURLs: [url]))

        // 2. Explicit cancellation on non-seg0 jump / stop clears and cancels immediately.
        let cancelSlot = HLSStartupPrefetchedStreamSlot()
        let cancelledPrefetch = HLSStartupPrefetchedStream(
            sourceURL: url, range: range, headers: [:], unclaimedExpiryNanoseconds: 2_000_000_000, transport: transport)
        cancelSlot.install(cancelledPrefetch)
        cancelSlot.cancelIfUnclaimed()
        XCTAssertTrue(cancelledPrefetch.isCancelled)
        XCTAssertNil(cancelSlot.claim(range: range, canonicalURLs: [url]))

        // 3. Once claimed, subsequent cancelIfUnclaimed calls must not disturb consumer ownership.
        let claimedSlot = HLSStartupPrefetchedStreamSlot()
        let claimedPrefetch = HLSStartupPrefetchedStream(
            sourceURL: url, range: range, headers: [:], unclaimedExpiryNanoseconds: 2_000_000_000, transport: transport)
        claimedSlot.install(claimedPrefetch)
        let claimed = try XCTUnwrap(claimedSlot.claim(range: range, canonicalURLs: [url]))
        claimedSlot.cancelIfUnclaimed()
        claimed.cancelIfUnclaimed()
        XCTAssertTrue(claimed.isClaimed)
        XCTAssertFalse(claimed.isCancelled)
        claimed.stream.cancel()
    }

    func testPrefetchedStreamWithHedgeHandsOffFastPrimaryWithZeroAlternateRequests() async throws {
        let payload = makeDeterministicPayload(length: 600 * 1024)
        let range = HTTPByteRange(start: 0, endInclusive: Int64(payload.count) - 1)
        let primaryURL = URL(string: "https://cdn-fast.example.test/seg0.m4s")!
        let backupURL = URL(string: "https://cdn-backup.example.test/seg0.m4s")!

        let prefetchTransport = ScriptedRangeTransport(fullPayload: payload) { _, _ in
            .chunks([payload.subdata(in: 0..<128 * 1024), payload.subdata(in: 128 * 1024..<payload.count)], terminalError: nil)
        }
        let alternateTransport = ScriptedRangeTransport(fullPayload: payload) { _, _ in
            .chunks([payload], terminalError: nil)
        }

        let prefetch = HLSStartupPrefetchedStream(
            sourceURL: primaryURL, range: range, headers: [:], unclaimedExpiryNanoseconds: 2_000_000_000,
            transport: prefetchTransport)
        try await Task.sleep(nanoseconds: 25_000_000)

        let header = Data("HTTP/1.1 200 OK\r\nContent-Length: \(payload.count)\r\n\r\n".utf8)
        let sink = RecordingRangeSink()
        let result = try await HLSRemoteRangeStreamer.streamPrefetchedWithHedge(
            prefetchedStream: prefetch.stream, prefetchedURL: primaryURL, prefetchedStartedAt: prefetch.startedAt,
            alternateURLs: [backupURL], range: range, headers: [:], responseHeader: header, sink: sink,
            cacheLimit: 2 * 1024 * 1024, startupChunkSize: 32 * 1024, closesConnection: false,
            hedgeDelayNanoseconds: 260_000_000, transferSnapshot: .startupDefault, environment: wifiEnv,
            paceMeter: HLSTransferPaceMeter(), transport: alternateTransport)

        XCTAssertEqual(Data(sink.collectedData().dropFirst(header.count)), payload)
        XCTAssertEqual(result.finalSourceURL, primaryURL)
        XCTAssertTrue(result.stalledURLs.isEmpty)
        XCTAssertTrue(alternateTransport.recordedRanges.isEmpty, "Fast prefetched primary must incur zero alternate CDN requests")
        result.cachePayload?.cleanup()
    }

    func testPrefetchedStreamWithHedgeRescuesHungPrimaryViaAlternateCDNWithinHedgeWindow() async throws {
        let payload = makeDeterministicPayload(length: 600 * 1024)
        let range = HTTPByteRange(start: 0, endInclusive: Int64(payload.count) - 1)
        let hungPrimaryURL = URL(string: "https://cdn-hung.example.test/seg0.m4s")!
        let healthyBackupURL = URL(string: "https://cdn-healthy.example.test/seg0.m4s")!

        let prefetchTransport = ScriptedRangeTransport(fullPayload: payload) { _, _ in
            .stallAfter([])
        }
        let alternateTransport = ScriptedRangeTransport(fullPayload: payload) { _, _ in
            .chunks([payload.subdata(in: 0..<128 * 1024), payload.subdata(in: 128 * 1024..<payload.count)], terminalError: nil)
        }

        let prefetch = HLSStartupPrefetchedStream(
            sourceURL: hungPrimaryURL, range: range, headers: [:], unclaimedExpiryNanoseconds: 5_000_000_000,
            transport: prefetchTransport)
        let header = Data("HTTP/1.1 200 OK\r\nContent-Length: \(payload.count)\r\n\r\n".utf8)
        let sink = RecordingRangeSink()

        let startedAt = CACurrentMediaTime()
        let result = try await HLSRemoteRangeStreamer.streamPrefetchedWithHedge(
            prefetchedStream: prefetch.stream, prefetchedURL: hungPrimaryURL, prefetchedStartedAt: prefetch.startedAt,
            alternateURLs: [healthyBackupURL], range: range, headers: [:], responseHeader: header, sink: sink,
            cacheLimit: 2 * 1024 * 1024, startupChunkSize: 32 * 1024, closesConnection: false,
            hedgeDelayNanoseconds: 60_000_000, transferSnapshot: .startupDefault, environment: wifiEnv,
            paceMeter: HLSTransferPaceMeter(), transport: alternateTransport)
        let elapsedSeconds = CACurrentMediaTime() - startedAt

        XCTAssertEqual(Data(sink.collectedData().dropFirst(header.count)), payload)
        XCTAssertEqual(result.finalSourceURL, healthyBackupURL)
        XCTAssertEqual(result.stalledURLs, [hungPrimaryURL])
        XCTAssertEqual(alternateTransport.recordedRanges.count, 1)
        XCTAssertLessThan(elapsedSeconds, 0.8, "Hung prefetched primary must fail over to alternate CDN within hedge window")
        result.cachePayload?.cleanup()
    }

    func testProductionSessionTransportStreamCancelUnblocksHungResponseAndMidBodyChunksImmediately() async throws {
        // Real loopback NWListener reproducing both exact Build 1109 production deadlocks:
        // 1. `/hang-headers` accepts TCP and never writes HTTP response headers.
        // 2. `/hang-body` writes HTTP 206 headers + 32 KiB body and then stalls forever.
        let payload = makeDeterministicPayload(length: 128 * 1024)
        let server = try LoopbackStallTestServer(payload: payload)
        defer { server.stop() }
        let port = try await server.start()

        // Case 1: cancelling while awaiting `response()` on real HLSRemoteRangeSystemTransport must return immediately.
        let hangHeadersURL = URL(string: "http://127.0.0.1:\(port)/hang-headers")!
        let range = HTTPByteRange(start: 0, endInclusive: Int64(payload.count - 1))
        let headersStream = HLSRemoteRangeSystemTransport.shared.start(
            request: HLSRemoteRangeStreamer.makeRangeRequest(url: hangHeadersURL, range: range, headers: [:]))
        let headersStart = CACurrentMediaTime()
        let cancelHeadersTask = Task {
            try? await Task.sleep(nanoseconds: 50_000_000)
            headersStream.cancel()
        }
        defer { cancelHeadersTask.cancel() }
        do {
            _ = try await headersStream.response()
            XCTFail("Cancelled real transport stream must not return a response")
        } catch {}
        let headersElapsed = CACurrentMediaTime() - headersStart
        XCTAssertLessThan(headersElapsed, 0.8, "Cancelling hung response() must unblock immediately without deadlocking")

        // Case 2: cancelling mid-body while iterating `chunks` on real HLSRemoteRangeSystemTransport must unblock immediately.
        let hangBodyURL = URL(string: "http://127.0.0.1:\(port)/hang-body")!
        let bodyStream = HLSRemoteRangeSystemTransport.shared.start(
            request: HLSRemoteRangeStreamer.makeRangeRequest(url: hangBodyURL, range: range, headers: [:]))
        let response = try await bodyStream.response()
        try HLSRemoteRangeResponseValidator.validate(response, requestedRange: range, url: hangBodyURL)

        var receivedBytes = 0
        var didCancelMidBody = false
        let bodyCancelStart = OSAllocatedUnfairLock<CFTimeInterval?>(initialState: nil)
        do {
            for try await chunk in bodyStream.chunks {
                receivedBytes += chunk.count
                if !didCancelMidBody, receivedBytes >= 32 * 1024 {
                    didCancelMidBody = true
                    bodyCancelStart.withLock { $0 = CACurrentMediaTime() }
                    bodyStream.cancel()
                }
            }
            XCTFail("Cancelling mid-body real transport stream must throw CancellationError instead of hanging or completing cleanly")
        } catch {
            XCTAssertTrue(didCancelMidBody, "Stream should have received partial body before watchdog cancellation")
        }
        let bodyCancelElapsed = bodyCancelStart.withLock { $0 }.map { CACurrentMediaTime() - $0 } ?? 999
        XCTAssertLessThan(bodyCancelElapsed, 0.8, "Cancelling mid-body chunks must unblock immediately without deadlocking")
    }

    func testProductionStreamResilientMidBodyWatchdogRescuesHungPrimaryOverRealLoopbackSocket() async throws {
        // Reproduces the exact mid-playback freeze bug: primary CDN sends 32 KiB then stalls,
        // watchdog cancels real `HLSRemoteRangeSessionTransportStream`, and streamResilient must
        // seamlessly resume the remaining bytes from `/healthy` without deadlocking.
        let payload = makeDeterministicPayload(length: 192 * 1024)
        let range = HTTPByteRange(start: 0, endInclusive: Int64(payload.count - 1))
        let server = try LoopbackStallTestServer(payload: payload)
        defer { server.stop() }
        let port = try await server.start()

        let hangBodyURL = URL(string: "http://127.0.0.1:\(port)/hang-body")!
        let healthyBackupURL = URL(string: "http://127.0.0.1:\(port)/healthy")!
        let header = Data("HTTP/1.1 200 OK\r\nContent-Length: \(payload.count)\r\n\r\n".utf8)
        let sink = RecordingRangeSink()

        let startedAt = CACurrentMediaTime()
        let result = try await HLSRemoteRangeStreamer.streamResilient(
            range: range, from: hangBodyURL, fallbackURLs: [healthyBackupURL], headers: [:], responseHeader: header,
            sink: sink, cacheLimit: 2 * 1024 * 1024, startupChunkSize: 32 * 1024, closesConnection: false,
            transferSnapshot: .startupDefault, environment: wifiEnv, paceMeter: HLSTransferPaceMeter(),
            transport: HLSRemoteRangeSystemTransport.shared, stallCheckIntervalNanoseconds: 30_000_000,
            stallTimeoutOverrideSeconds: 0.15)
        let elapsedSeconds = CACurrentMediaTime() - startedAt

        XCTAssertEqual(Data(sink.collectedData().dropFirst(header.count)), payload)
        XCTAssertEqual(result.finalSourceURL, healthyBackupURL)
        XCTAssertEqual(result.resumedCount, 1)
        XCTAssertEqual(result.stalledURLs, [hangBodyURL])
        XCTAssertLessThan(elapsedSeconds, 1.5, "Mid-body stall watchdog must resume over real URLSession without deadlocking")
        result.cachePayload?.cleanup()
    }

    func testProductionStreamPrefetchedWithHedgeRescuesHungPrimaryOverRealLoopbackSocketWithoutDeadlock() async throws {
        // Exercises `streamPrefetchedWithHedge` with the REAL `HLSRemoteRangeSystemTransport.shared`
        // (not a mock transport) so cancelling the hung primary inside `withThrowingTaskGroup`
        // must unblock and hand off the full segment from the healthy alternate immediately.
        let payload = makeDeterministicPayload(length: 192 * 1024)
        let range = HTTPByteRange(start: 0, endInclusive: Int64(payload.count - 1))
        let server = try LoopbackStallTestServer(payload: payload)
        defer { server.stop() }
        let port = try await server.start()

        let hungPrimaryURL = URL(string: "http://127.0.0.1:\(port)/hang-headers")!
        let healthyBackupURL = URL(string: "http://127.0.0.1:\(port)/healthy")!

        let prefetch = HLSStartupPrefetchedStream(
            sourceURL: hungPrimaryURL, range: range, headers: [:], unclaimedExpiryNanoseconds: 5_000_000_000,
            transport: HLSRemoteRangeSystemTransport.shared)
        let header = Data("HTTP/1.1 200 OK\r\nContent-Length: \(payload.count)\r\n\r\n".utf8)
        let sink = RecordingRangeSink()

        let startedAt = CACurrentMediaTime()
        let result = try await HLSRemoteRangeStreamer.streamPrefetchedWithHedge(
            prefetchedStream: prefetch.stream, prefetchedURL: hungPrimaryURL, prefetchedStartedAt: prefetch.startedAt,
            alternateURLs: [healthyBackupURL], range: range, headers: [:], responseHeader: header, sink: sink,
            cacheLimit: 2 * 1024 * 1024, startupChunkSize: 32 * 1024, closesConnection: false,
            hedgeDelayNanoseconds: 60_000_000, transferSnapshot: .startupDefault, environment: wifiEnv,
            paceMeter: HLSTransferPaceMeter(), transport: HLSRemoteRangeSystemTransport.shared)
        let elapsedSeconds = CACurrentMediaTime() - startedAt

        XCTAssertEqual(Data(sink.collectedData().dropFirst(header.count)), payload)
        XCTAssertEqual(result.finalSourceURL, healthyBackupURL)
        XCTAssertEqual(result.stalledURLs, [hungPrimaryURL])
        XCTAssertLessThan(elapsedSeconds, 1.0, "Real-socket hedged prefetch must not deadlock when cancelling hung primary")
        result.cachePayload?.cleanup()
    }

    func testRequestPrioritySchedulerPreCancelledAcquireNeverLeaksWaiterOrPermit() async {
        let scheduler = HLSRequestPriorityScheduler(
            configuration: .init(maxTotalConcurrency: 1, maxPrefetchConcurrency: 1, reservedAudioSlots: 0))
        let cancelledTask = Task {
            try await scheduler.withPermit(priority: .urgent, isAudio: false, deadlineSeconds: 1.0) {
                return 42
            }
        }
        cancelledTask.cancel()
        _ = try? await cancelledTask.value

        let metrics = scheduler.metricsSnapshot()
        XCTAssertEqual(metrics.activeTotal, 0)
        XCTAssertEqual(metrics.queuedCount, 0)

        let subsequent = try? await scheduler.withPermit(priority: .urgent, isAudio: false, deadlineSeconds: 1.0) {
            return 99
        }
        XCTAssertEqual(subsequent, 99)
    }

    private func makeDeterministicPayload(length: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: length)
        for index in 0..<length {
            bytes[index] = UInt8((index &* 31 &+ (index >> 8) &* 17) & 0xFF)
        }
        return Data(bytes)
    }

    private static func parseRequestRange(_ request: URLRequest) -> HTTPByteRange {
        let header = request.value(forHTTPHeaderField: "Range") ?? ""
        let raw = header.replacingOccurrences(of: "bytes=", with: "")
        return HTTPByteRange(rawValue: raw)!
    }
}

private final class AsyncGate: @unchecked Sendable {
    private struct State {
        var opened = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }
    private let lock = OSAllocatedUnfairLock(initialState: State())

    func open() {
        let waiters = lock.withLock { state -> [CheckedContinuation<Void, Never>] in
            guard !state.opened else { return [] }
            state.opened = true
            let list = state.waiters
            state.waiters.removeAll()
            return list
        }
        waiters.forEach { $0.resume() }
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let immediate = lock.withLock { state -> Bool in
                if state.opened { return true }
                state.waiters.append(continuation)
                return false
            }
            if immediate { continuation.resume() }
        }
    }
}

private final class RecordingRangeSink: HLSRangeOutputSink, @unchecked Sendable {
    private struct State {
        var data = Data()
        var writes = 0
        var closed = false
    }
    private let lock = OSAllocatedUnfairLock(initialState: State())
    private let failAfterWrites: Int?

    init(failAfterWrites: Int? = nil) {
        self.failAfterWrites = failAfterWrites
    }

    func write(_ data: Data) async throws {
        let shouldFail = lock.withLock { state -> Bool in
            state.writes += 1
            if let limit = failAfterWrites, state.writes > limit { return true }
            state.data.append(data)
            return false
        }
        if shouldFail {
            throw HLSRangeLocalConnectionFailure.brokenPipe
        }
    }

    func close() {
        lock.withLock { $0.closed = true }
    }

    func collectedData() -> Data { lock.withLock { $0.data } }
    var wasClosed: Bool { lock.withLock { $0.closed } }
}

private enum HLSRangeLocalConnectionFailure: Error { case brokenPipe }

private final class ScriptedRangeTransport: HLSRemoteRangeTransport, @unchecked Sendable {
    enum Behavior: Sendable {
        case chunks([Data], terminalError: Error?)
        case delayedChunks([Data], delayMilliseconds: Int, terminalError: Error?)
        case stallAfter([Data])
    }

    private final class ScriptedStream: HLSRemoteRangeTransportStream, @unchecked Sendable {
        let urlResponse: URLResponse
        let chunks: AsyncThrowingStream<Data, Error>
        private let continuation: AsyncThrowingStream<Data, Error>.Continuation
        private let cancelled = OSAllocatedUnfairLock(initialState: false)
        private var producerTask: Task<Void, Never>?

        init(response: URLResponse, behavior: Behavior) {
            self.urlResponse = response
            var cont: AsyncThrowingStream<Data, Error>.Continuation?
            self.chunks = AsyncThrowingStream(Data.self) { cont = $0 }
            self.continuation = cont!
            self.producerTask = Task { [weak self] in
                guard let self else { return }
                switch behavior {
                case .chunks(let pieces, let terminalError):
                    for piece in pieces {
                        if self.isCancelled { return }
                        self.continuation.yield(piece)
                        try? await Task.sleep(for: .milliseconds(5))
                    }
                    if self.isCancelled { return }
                    if let terminalError {
                        self.continuation.finish(throwing: terminalError)
                    } else {
                        self.continuation.finish()
                    }
                case .delayedChunks(let pieces, let delayMilliseconds, let terminalError):
                    try? await Task.sleep(for: .milliseconds(delayMilliseconds))
                    for piece in pieces {
                        if self.isCancelled { return }
                        self.continuation.yield(piece)
                        try? await Task.sleep(for: .milliseconds(5))
                    }
                    if self.isCancelled { return }
                    if let terminalError {
                        self.continuation.finish(throwing: terminalError)
                    } else {
                        self.continuation.finish()
                    }
                case .stallAfter(let pieces):
                    for piece in pieces {
                        if self.isCancelled { return }
                        self.continuation.yield(piece)
                        try? await Task.sleep(for: .milliseconds(5))
                    }
                    // Hang indefinitely until cancelled by watchdog!
                    while !self.isCancelled && !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                }
            }
        }

        private var isCancelled: Bool { cancelled.withLock { $0 } }

        func response() async throws -> URLResponse {
            if isCancelled { throw URLError(.cancelled) }
            return urlResponse
        }

        func cancel() {
            let first = cancelled.withLock { state -> Bool in
                guard !state else { return false }
                state = true
                return true
            }
            guard first else { return }
            producerTask?.cancel()
            continuation.finish(throwing: URLError(.cancelled))
        }
    }

    private let fullPayload: Data
    private let baseOffset: Int64
    private let handler: @Sendable (URLRequest, Int) -> Behavior
    private let stateLock = OSAllocatedUnfairLock(initialState: (attempts: 0, ranges: [String]()))

    var recordedRanges: [String] { stateLock.withLock { $0.ranges } }

    init(fullPayload: Data, baseOffset: Int64 = 0, handler: @escaping @Sendable (URLRequest, Int) -> Behavior) {
        self.fullPayload = fullPayload
        self.baseOffset = baseOffset
        self.handler = handler
    }

    func start(request: URLRequest) -> any HLSRemoteRangeTransportStream {
        let rangeHeader = request.value(forHTTPHeaderField: "Range") ?? ""
        let attempt = stateLock.withLock { state -> Int in
            let current = state.attempts
            state.attempts += 1
            state.ranges.append(rangeHeader)
            return current
        }
        let raw = rangeHeader.replacingOccurrences(of: "bytes=", with: "")
        let reqRange = HTTPByteRange(rawValue: raw) ?? HTTPByteRange(start: 0, endInclusive: 0)
        let total = baseOffset + Int64(fullPayload.count)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 206,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Range": "bytes \(reqRange.start)-\(reqRange.endInclusive)/\(total)"])!
        return ScriptedStream(response: response, behavior: handler(request, attempt))
    }
}

nonisolated private final class CancelledResponseRangeTransport: HLSRemoteRangeTransport {
    private final class CancelledStream: HLSRemoteRangeTransportStream {
        let chunks: AsyncThrowingStream<Data, Error> = AsyncThrowingStream { $0.finish(throwing: URLError(.cancelled)) }
        func response() async throws -> URLResponse { throw URLError(.cancelled) }
        func cancel() {}
    }
    private let starts = OSAllocatedUnfairLock(initialState: 0)
    var startCount: Int { starts.withLock { $0 } }
    func start(request: URLRequest) -> any HLSRemoteRangeTransportStream {
        starts.withLock { $0 += 1 }
        return CancelledStream()
    }
}

nonisolated private final class LoopbackStallTestServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "cc.bili.test.loopback-stall-server")
    private let listener: NWListener
    private let payload: Data
    private let stateLock = OSAllocatedUnfairLock<[ObjectIdentifier: NWConnection]>(initialState: [:])

    init(payload: Data) throws {
        self.payload = payload
        self.listener = try NWListener(using: HLSLoopbackEndpointPolicy.tcpListenerParameters(), on: .any)
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    guard let port = self.listener.port?.rawValue else { return }
                    let shouldResume = resumed.withLock { done -> Bool in
                        guard !done else { return false }
                        done = true
                        return true
                    }
                    if shouldResume { continuation.resume(returning: port) }
                case .failed(let error):
                    let shouldResume = resumed.withLock { done -> Bool in
                        guard !done else { return false }
                        done = true
                        return true
                    }
                    if shouldResume { continuation.resume(throwing: error) }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection)
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
        let connections = stateLock.withLock { dict -> [NWConnection] in
            let values = Array(dict.values)
            dict.removeAll()
            return values
        }
        connections.forEach { $0.cancel() }
    }

    private func handle(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        stateLock.withLock { $0[id] = connection }
        connection.stateUpdateHandler = { [weak self] state in
            if case .cancelled = state {
                _ = self?.stateLock.withLock { $0.removeValue(forKey: id) }
            } else if case .failed = state {
                _ = self?.stateLock.withLock { $0.removeValue(forKey: id) }
            }
        }
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self, error == nil else {
                connection.cancel()
                return
            }
            var accumulated = buffer
            if let data { accumulated.append(data) }
            guard let headerEnd = accumulated.range(of: Data("\r\n\r\n".utf8)) else {
                if isComplete { connection.cancel() } else { self.receive(on: connection, buffer: accumulated) }
                return
            }
            let rawHeaderData = Data(accumulated[..<headerEnd.upperBound])
            let parsed = HLSProxyRequest(data: rawHeaderData)
            let path = parsed?.path ?? ""
            if path.contains("hang-headers") {
                // Intentionally hold the TCP connection open without writing any bytes.
                return
            }
            let requested = parsed?.range?.clamped(toLength: Int64(self.payload.count))
                ?? HTTPByteRange(start: 0, endInclusive: Int64(max(self.payload.count - 1, 0)))
            let slice = self.payload.subdata(in: Int(requested.start)..<(Int(requested.endInclusive) + 1))
            let headers =
                "HTTP/1.1 206 Partial Content\r\n"
                + "Content-Type: video/mp4\r\n"
                + "Content-Range: bytes \(requested.start)-\(requested.endInclusive)/\(self.payload.count)\r\n"
                + "Content-Length: \(slice.count)\r\n"
                + "Connection: close\r\n\r\n"
            if path.contains("hang-body") {
                var partial = Data(headers.utf8)
                partial.append(slice.prefix(32 * 1024))
                connection.send(content: partial, completion: .contentProcessed { _ in
                    // Intentionally stall after sending the first 32 KiB without closing the socket.
                })
                return
            }
            var full = Data(headers.utf8)
            full.append(slice)
            connection.send(content: full, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
}
