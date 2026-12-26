import AVFoundation
import XCTest

@testable import bili

/// 同步层弹幕后端的确定性单测：泳道分配、后端选择、物化/回收生命周期。
/// 时间轴驱动的动画由 Core Animation 呈现，这里只断言排程与结构状态。
@MainActor final class DanmakuSynchronizedLayerTests: XCTestCase {
    private var retainedPlayers: [AVPlayer] = []

    override func tearDown() {
        retainedPlayers.removeAll()
        super.tearDown()
    }

    func testGlyphCacheReleasesLinkedEntriesOnClearAndDeinit() throws {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        for clear in [true, false] {
            weak var observed: DanmakuSyncCachedText?
            var cache: DanmakuBoundedGlyphCache? = DanmakuBoundedGlyphCache(totalCostLimit: 32, countLimit: 2)
            for key in ["a", "b", "c"] {
                let glyph = DanmakuSyncCachedText(image: image, size: CGSize(width: 2, height: 2))
                if key == "a" { observed = glyph }
                if key == "c" { XCTAssertTrue(cache?.object(forKey: "a") === observed) }
                cache?.setObject(glyph, forKey: key, cost: 16)
            }
            XCTAssertNil(cache?.object(forKey: "b"))
            XCTAssertNotNil(observed)
            if clear {
                cache?.removeAllObjects()
                XCTAssertNil(observed)
            }
            cache = nil
            XCTAssertNil(observed)
        }
    }

    // MARK: Lane allocator
    func testNarrowPortraitBandDoesNotAllocateAnOutOfBoundsStaticLane() {
        var single = DanmakuSyncLaneAllocator(laneCount: 1, staticLaneCount: 1)
        XCTAssertEqual(single.reserveTopLane(at: 0, duration: 4, allowsOverlap: false), 0)
        XCTAssertNil(single.reserveTopLane(at: 1, duration: 4, allowsOverlap: false))
        XCTAssertEqual(single.reserveBottomLane(at: 0, duration: 4, allowsOverlap: false), 0)
        XCTAssertNil(single.reserveBottomLane(at: 1, duration: 4, allowsOverlap: false))
        XCTAssertEqual(DanmakuSyncLaneAllocator(laneCount: 1).topFreeAt.count, 2)
    }
    func testScrollingLaneReusesOnlyAfterEntrySweepPassesTail() {
        // 单泳道：精确验证“尾端被进场点扫过”这一复用门控。
        var allocator = DanmakuSyncLaneAllocator(laneCount: 1)
        let reusable = 7.2 * 80 / (400 + 80)
        XCTAssertEqual(allocator.reserveScrollingLane(at: 0, reusableAt: reusable, allowsOverlap: false), 0)
        // 尾端未扫过前不得复用 → 无可用泳道。
        XCTAssertNil(allocator.reserveScrollingLane(at: reusable - 0.05, reusableAt: 5, allowsOverlap: false))
        // 扫过后可复用。
        XCTAssertEqual(allocator.reserveScrollingLane(at: reusable + 0.05, reusableAt: 5, allowsOverlap: false), 0)
    }
    func testScrollingLanesRotateToSpreadBullets() {
        // 全部空闲时连续分配应轮转铺开到不同泳道，而不是永远挤在最上面一条。
        var allocator = DanmakuSyncLaneAllocator(laneCount: 4)
        var lanes: [Int] = []
        for _ in 0..<4 {
            if let lane = allocator.reserveScrollingLane(at: 0, reusableAt: 10, allowsOverlap: false) {
                lanes.append(lane)
            }
        }
        XCTAssertEqual(Set(lanes).count, 4, "连续分配应铺开到全部泳道")
        XCTAssertNil(allocator.reserveScrollingLane(at: 0, reusableAt: 10, allowsOverlap: false), "泳道占满且不允许重叠时应交给调用方排队")
    }
    func testLaneAllocatorOverlapFallbackStaysInBoundsWhenAllLanesBusy() {
        var allocator = DanmakuSyncLaneAllocator(laneCount: 2)
        _ = allocator.reserveScrollingLane(at: 0, reusableAt: 10, allowsOverlap: true)
        _ = allocator.reserveScrollingLane(at: 0, reusableAt: 10, allowsOverlap: true)
        // 允许重叠时全忙选最早空闲的一条，永不返回越界。
        let overflow = allocator.reserveScrollingLane(at: 0, reusableAt: 10, allowsOverlap: true)
        XCTAssertNotNil(overflow)
        XCTAssertTrue((0..<2).contains(overflow!))
    }
    func testOverlapFallbackKeepsLongerLaneReservation() {
        var allocator = DanmakuSyncLaneAllocator(laneCount: 1)
        _ = allocator.reserveScrollingLane(at: 0, reusableAt: 10, allowsOverlap: false)
        _ = allocator.reserveScrollingLane(at: 1, reusableAt: 2, allowsOverlap: true)
        XCTAssertEqual(allocator.scrollingFreeAt[0], 10)
        _ = allocator.reserveTopLane(at: 0, duration: 10, allowsOverlap: false)
        _ = allocator.reserveTopLane(at: 0, duration: 10, allowsOverlap: false)
        _ = allocator.reserveTopLane(at: 1, duration: 1, allowsOverlap: true)
        XCTAssertEqual(allocator.topFreeAt[0], 10)
    }
    func testOverlapDisabledSkipsWhenAllLanesBusy() {
        var allocator = DanmakuSyncLaneAllocator(laneCount: 2)
        XCTAssertNotNil(allocator.reserveScrollingLane(at: 0, reusableAt: 10, allowsOverlap: false))
        XCTAssertNotNil(allocator.reserveScrollingLane(at: 0, reusableAt: 10, allowsOverlap: false))
        // 泳道占满且不允许重叠时交给调用方排队（返回 nil），而不是叠上去。
        XCTAssertNil(allocator.reserveScrollingLane(at: 0, reusableAt: 10, allowsOverlap: false))
        // 允许重叠时回退最早空闲泳道（旧行为）。
        XCTAssertNotNil(allocator.reserveScrollingLane(at: 0, reusableAt: 10, allowsOverlap: true))
    }
    func testStaticLanesUseFullDurationAndIndependentPools() {
        var allocator = DanmakuSyncLaneAllocator(laneCount: 3)
        XCTAssertEqual(allocator.reserveTopLane(at: 0, duration: 4, allowsOverlap: true), 0)
        XCTAssertEqual(allocator.reserveTopLane(at: 1, duration: 4, allowsOverlap: true), 1)
        // 顶部泳道占满 4s；底部泳道独立记账，不受顶部影响。
        XCTAssertEqual(allocator.reserveBottomLane(at: 1, duration: 4, allowsOverlap: true), 0)
        XCTAssertEqual(allocator.reserveTopLane(at: 4.1, duration: 4, allowsOverlap: true), 0)
    }
    // MARK: Host & Clock Mode
    func testHostInstallsSynchronizedLayerAndForwardsClockModeAndCanvasSize() throws {
        let host = DanmakuRendererHostView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        defer { host.stop() }
        host.setClockMode(.avPlayer)
        XCTAssertTrue(host.usesSynchronizedLayer)
        let child = try XCTUnwrap(host.subviews.first as? DanmakuSynchronizedLayerView)
        host.frame.size.height = 220
        host.layoutIfNeeded()
        XCTAssertEqual(child.frame, host.bounds)
        host.setLogicalCanvasSize(CGSize(width: 390, height: 600))
        XCTAssertEqual(child.frame.size.height, 600)
        for invalid in [
            CGSize.zero, CGSize(width: CGFloat.nan, height: 600), CGSize(width: 390, height: CGFloat.infinity),
            CGSize(width: -1, height: 600),
        ] {
            host.setLogicalCanvasSize(invalid)
            XCTAssertEqual(child.frame, host.bounds)
        }
        host.setClockMode(.standalone)
        XCTAssertTrue(host.usesSynchronizedLayer)
        XCTAssertTrue(host.subviews.first === child)
        host.stop()
        XCTAssertFalse(host.usesSynchronizedLayer)
        XCTAssertTrue(host.subviews.isEmpty)
    }
    // MARK: Materialization lifecycle
    func testAttachPlayerAndApplyMaterializesWindowedItems() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let item = AVPlayerItem(url: URL(string: "https://example.invalid/danmaku-sync-probe.m4s")!)
        let player = AVPlayer(playerItem: item)
        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(view)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        let configuration = DanmakuOverlayConfiguration(
            items: [
                DanmakuItem(id: "a", time: 0.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "同步层弹幕"),
                DanmakuItem(id: "b", time: 1.4, mode: 5, fontSize: 25, color: 0xFFFFFF, text: "顶部弹幕"),
            ], itemsRevision: 1, currentTime: 0, isPlaying: true, playbackRate: 1, isEnabled: true,
            hasPresentedPlayback: true, isLoadShedding: false, settings: DanmakuSettings(), topInset: 0, bottomInset: 0)
        view.apply(configuration: configuration)
        XCTAssertFalse(view.isSyncLayerInstalled, "未提供播放器时不挂同步层")
        view.attachPlaybackPlayer(player)
        XCTAssertTrue(view.isSyncLayerInstalled, "attach 后应按 currentItem 挂同步层")
        // 排程前瞻窗口 2s：0.2s 滚动弹幕与 1.4s 顶部弹幕都在窗口内，应立即物化。
        XCTAssertEqual(view.activeDanmakuCount, 2)
        let pooled = view.pooledLayerCount
        view.stop()
        XCTAssertEqual(view.activeDanmakuCount, 0)
        XCTAssertFalse(view.isSyncLayerInstalled)
        XCTAssertGreaterThanOrEqual(view.pooledLayerCount, pooled)
    }
    func testDisabledConfigurationTearsDownRendering() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let item = AVPlayerItem(url: URL(string: "https://example.invalid/danmaku-sync-probe.m4s")!)
        let player = AVPlayer(playerItem: item)
        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(view)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        view.attachPlaybackPlayer(player)
        view.apply(
            configuration: DanmakuOverlayConfiguration(
                items: [DanmakuItem(id: "a", time: 0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "x")],
                itemsRevision: 1, currentTime: 0, isPlaying: true, playbackRate: 1, isEnabled: false,
                hasPresentedPlayback: true, isLoadShedding: false, settings: DanmakuSettings(), topInset: 0,
                bottomInset: 0))
        XCTAssertFalse(view.isSyncLayerInstalled)
        XCTAssertEqual(view.activeDanmakuCount, 0)
    }
    // MARK: Scheduling backpressure（竖屏少泳道下的连续进场）
    /// 泳道占满时弹幕排队等下一拍重试，而不是被永久丢弃；泳道释放后继续进场。
    /// 400×200 画布 + 100% 区域 = 6 条滚动泳道；10 字文本（位图 ≈187pt）
    /// 时长 (400+187)/124 ≈ 4.7s，尾端被扫过 ≈ 开始 + 1.5s。
    func testBusyLanesQueueInsteadOfDropping() throws {
        let (view, window) = try makeAttachedView(width: 400, height: 200)
        defer { window.isHidden = true }
        let longText = "弹幕排队占位测试文本"
        let items = (0..<12).map { index in
            DanmakuItem(id: "queue-\(index)", time: 0.4, mode: 1, fontSize: 25, color: 0xFFFFFF, text: longText)
        }
        view.apply(
            configuration: Self.configuration(
                items: items, settings: DanmakuSettings(danmakuKit: .init(displayArea: .full))))
        // 首拍只放进 6 条泳道；其余 6 条排队（未消耗、未丢弃）。
        XCTAssertEqual(view.activeDanmakuCount, 6)
        XCTAssertEqual(view.debugPendingDanmakuCount, 6)
        // 泳道仍被占（尾端 1.91s 后才被扫过）：排队继续等待，不丢弃。
        view.debugScheduleForTesting(at: 1.0)
        XCTAssertEqual(view.activeDanmakuCount, 6)
        XCTAssertEqual(view.debugPendingDanmakuCount, 6)
        // 泳道释放（1.91s ≤ 2.0s 且仍在 3s 排队宽限内）：排队的 6 条继续进场。
        view.debugScheduleForTesting(at: 2.0)
        XCTAssertEqual(view.activeDanmakuCount, 12)
        XCTAssertEqual(view.debugPendingDanmakuCount, 0)
        let beginsAfterRetry = view.debugScrollAnimationBeginTimes
        XCTAssertEqual(beginsAfterRetry.count, 12)
        for (actual, expected) in zip(beginsAfterRetry.suffix(6), [2.0, 2.01, 2.02, 2.03, 2.04, 2.05]) {
            XCTAssertEqual(actual, expected, accuracy: 0.001)
        }
        view.debugScheduleForTesting(at: 4.0)
        XCTAssertEqual(view.activeDanmakuCount, 12)
        XCTAssertEqual(view.debugPendingDanmakuCount, 0)
    }
    /// Same-time rolling comments should enter in small, deterministic steps.
    /// A timestamp already separated from the burst keeps its original media start.
    func testBunchedRollingStartsAreSpacedWithoutMovingIsolatedTimestamp() throws {
        let (view, window) = try makeAttachedView(width: 400, height: 200)
        defer { window.isHidden = true }
        view.apply(
            configuration: Self.configuration(
                items: [
                    DanmakuItem(id: "burst-a", time: 0.4, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "同刻弹幕一"),
                    DanmakuItem(id: "burst-b", time: 0.4, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "同刻弹幕二"),
                    DanmakuItem(id: "burst-c", time: 0.4, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "同刻弹幕三"),
                    DanmakuItem(id: "isolated", time: 0.8, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "独立时间戳"),
                ], settings: DanmakuSettings(danmakuKit: .init(displayArea: .full))))
        let begins = view.debugScrollAnimationBeginTimes
        XCTAssertEqual(begins.count, 4)
        for (actual, expected) in zip(begins, [0.4, 0.41, 0.42, 0.8]) {
            XCTAssertEqual(actual, expected, accuracy: 0.001)
        }
    }
    func testOverlapAllowedStillSpreadsBunchedRollingStarts() throws {
        let (view, window) = try makeAttachedView(width: 400, height: 200)
        defer { window.isHidden = true }
        let items = (0..<7).map { index in
            DanmakuItem(
                id: "overlap-\(index)", time: 0.4, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "允许重叠弹幕 \(index)")
        }
        view.apply(
            configuration: Self.configuration(
                items: items,
                settings: DanmakuSettings(danmakuKit: .init(displayArea: .full, allowsDanmakuOverlap: true))))
        let begins = view.debugScrollAnimationBeginTimes
        XCTAssertEqual(view.activeDanmakuCount, 7)
        XCTAssertEqual(begins.count, 7)
        for pair in zip(begins, begins.dropFirst()) { XCTAssertGreaterThanOrEqual(pair.1 - pair.0, 0.009) }
    }
    /// 迟到弹幕（重放回看窗口内）从右缘进场：动画 beginTime 钳制到当前媒体时刻。
    func testLateItemEntersFromRightEdgeWithClampedBeginTime() throws {
        let (view, window) = try makeAttachedView(width: 400, height: 200)
        defer { window.isHidden = true }
        view.apply(
            configuration: Self.configuration(
                items: [DanmakuItem(id: "late", time: 4.5, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "迟到弹幕")],
                settings: DanmakuSettings(danmakuKit: .init(displayArea: .full))))
        XCTAssertEqual(view.activeDanmakuCount, 0)
        // 0.5s 迟到（宽限 2.5s 内）：立即进场，beginTime = 当前时刻而非过去的 4.5s。
        view.debugScheduleForTesting(at: 5.0)
        XCTAssertEqual(view.activeDanmakuCount, 1)
        let beginTime = try XCTUnwrap(view.debugFirstScrollAnimationBeginTime)
        XCTAssertEqual(beginTime, 5.0, accuracy: 0.001)
    }
    /// A seek rebuild clears old scheduled starts, so replayed comments aren't held
    /// behind entries that belonged to the pre-seek media timeline.
    func testTimelineResynchronizationResetsRollingStartSpacing() throws {
        let (view, window) = try makeAttachedView(width: 400, height: 200)
        defer { window.isHidden = true }
        view.apply(
            configuration: Self.configuration(
                items: [
                    DanmakuItem(id: "replay-a", time: 0.4, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "重放弹幕一"),
                    DanmakuItem(id: "replay-b", time: 0.4, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "重放弹幕二"),
                    DanmakuItem(id: "future-a", time: 2.4, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "未来弹幕一"),
                    DanmakuItem(id: "future-b", time: 2.4, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "未来弹幕二"),
                ], settings: DanmakuSettings(danmakuKit: .init(displayArea: .full))))
        view.debugScheduleForTesting(at: 0.5)
        let beginsBeforeSeek = view.debugScrollAnimationBeginTimes
        XCTAssertEqual(beginsBeforeSeek.count, 4)
        for (actual, expected) in zip(beginsBeforeSeek, [0.4, 0.41, 2.4, 2.41]) {
            XCTAssertEqual(actual, expected, accuracy: 0.001)
        }
        view.debugResynchronizeForTesting(at: 0.5)
        let replayBegins = view.debugScrollAnimationBeginTimes
        XCTAssertEqual(replayBegins.count, 4)
        for (actual, expected) in zip(replayBegins.prefix(2), [0.5, 0.51]) {
            XCTAssertEqual(actual, expected, accuracy: 0.001)
        }
    }
    /// 超过排队宽限的弹幕放弃展示，游标前进（不堆积）。
    func testVeryLateItemIsSkipped() throws {
        let (view, window) = try makeAttachedView(width: 400, height: 200)
        defer { window.isHidden = true }
        view.apply(
            configuration: Self.configuration(
                items: [DanmakuItem(id: "stale", time: 4.5, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "过期弹幕")],
                settings: DanmakuSettings(danmakuKit: .init(displayArea: .full))))
        view.debugScheduleForTesting(at: 8.0)
        XCTAssertEqual(view.activeDanmakuCount, 0)
        XCTAssertEqual(view.debugPendingDanmakuCount, 0)
    }
    // MARK: Dedup（窗口重发后游标回退不得重复放置）
    /// 生产链路约每 8s 重发窗口，新物品并入会触发游标回退重扫。
    /// 已物化的物品必须被跳过，否则同一句弹幕会重复进场并叠在原弹幕上。
    func testCursorRewindDoesNotRePlaceMaterializedItems() throws {
        let (view, window) = try makeAttachedView(width: 400, height: 200)
        defer { window.isHidden = true }
        let base = [
            DanmakuItem(id: "a", time: 0.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "第一句"),
            DanmakuItem(id: "b", time: 1.4, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "第二句"),
        ]
        view.apply(
            configuration: Self.configuration(
                items: base, settings: DanmakuSettings(danmakuKit: .init(displayArea: .full))))
        XCTAssertEqual(view.activeDanmakuCount, 2)
        // 窗口推进：新物品加入使 merged != current → 触发 positionCursor 回退。
        let withNew = base + [DanmakuItem(id: "c", time: 3.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "第三句")]
        view.apply(
            configuration: Self.configuration(
                items: withNew, settings: DanmakuSettings(danmakuKit: .init(displayArea: .full))))
        // 回退后重扫：已物化的 a/b 不得重复放置（c 在 2s 前瞻外）。
        view.debugScheduleForTesting(at: 0)
        XCTAssertEqual(view.activeDanmakuCount, 2, "已上屏弹幕被重复放置会造成重叠")
    }
    // MARK: Display area（显示区域占比 → 滚动泳道数）
    /// 竖屏生产几何 430×242、topInset 8 / bottomInset 54 → 内容区高 180。
    /// 泳道高 30 时，占比 0.25/0.5/0.75/1.0 应分别解析出 1/3/4/6 条滚动泳道。
    func testDisplayAreaFractionScalesScrollLaneCount() {
        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: 430, height: 242))
        let expected: [(Double, Int)] = [(0.25, 1), (0.5, 3), (0.75, 4), (1.0, 6)]
        for (fraction, lanes) in expected {
            view.apply(
                configuration: DanmakuOverlayConfiguration(
                    items: [], itemsRevision: 1, currentTime: 0, isPlaying: true, playbackRate: 1, isEnabled: true,
                    hasPresentedPlayback: true, isLoadShedding: false,
                    settings: DanmakuSettings(danmakuKit: .init(displayArea: .init(fraction: fraction))), topInset: 8,
                    bottomInset: 54))
            XCTAssertEqual(view.debugContentFrameHeight, 180, accuracy: 0.5, "内容区高应为 242-8-54")
            XCTAssertEqual(view.debugScrollLaneCount, lanes, "显示区域 \(Int(fraction * 100))% 应解析出 \(lanes) 条滚动泳道")
        }
    }
    func testSwitchingPlaybackPlayerBeforeDeactivatingRenderingDoesNotThrowOnTimeObserverRemoval() throws {
        let (view, window) = try makeAttachedView(width: 430, height: 242)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        let settings = DanmakuSettings()
        view.apply(configuration: Self.configuration(items: [], settings: settings))
        let nextItem = AVPlayerItem(url: URL(string: "https://example.invalid/danmaku-sync-probe-next.m4s")!)
        let nextPlayer = AVPlayer(playerItem: nextItem)
        view.attachPlaybackPlayer(nextPlayer)
        // 模拟清晰度切流：先切换 AVPlayer，随后进入未首帧起播态触发 teardownRendering()
        view.apply(
            configuration: DanmakuOverlayConfiguration(
                items: [], itemsRevision: 2, currentTime: 0, isPlaying: false, playbackRate: 1, isEnabled: true,
                hasPresentedPlayback: false, isLoadShedding: false, settings: settings, topInset: 0, bottomInset: 0))
        view.apply(configuration: Self.configuration(items: [], settings: settings))
    }
    func testMissingEmotePrefetchInvalidatesCacheAndRefreshesActiveBulletLayer() async throws {
        final class MockEmoteStore {
            var images: [URL: UIImage] = [:]
            var loadCount = 0
            private var continuation: CheckedContinuation<UIImage?, Never>?
            func suspendLoad() async -> UIImage? {
                loadCount += 1
                return await withCheckedContinuation { continuation in self.continuation = continuation }
            }
            func completeLoad(for url: URL, image: UIImage) {
                images[url] = image
                let pending = continuation
                continuation = nil
                pending?.resume(returning: image)
            }
        }
        let (view, window) = try makeAttachedView(width: 430, height: 242)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        let emoteURL = URL(string: "https://example.invalid/doge.png")!
        let emoteStore = MockEmoteStore()
        view.cachedEmoteImageProvider = { emoteStore.images[$0] }
        view.loadEmoteImageHandler = { _ in await emoteStore.suspendLoad() }
        let emote = BiliInlineEmote(token: "[doge]", url: emoteURL.absoluteString, width: 40, height: 40)
        let firstItem = DanmakuItem(
            id: "em-1", time: 0.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "[doge] 好耶",
            inlineEmotes: ["[doge]": emote])
        let secondItem = DanmakuItem(
            id: "em-2", time: 2.5, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "[doge] 好耶",
            inlineEmotes: ["[doge]": emote])
        let settings = DanmakuSettings()
        view.apply(configuration: Self.configuration(items: [firstItem, secondItem], settings: settings))
        view.debugScheduleForTesting(at: 0)
        let placeholderCGImage = try XCTUnwrap(view.debugActiveBulletContents(for: "em-1"))
        let placeholderPNG = try XCTUnwrap(UIImage(cgImage: placeholderCGImage).pngData())
        XCTAssertEqual(view.debugCachedTextHasMissingEmotes(for: firstItem, settings: settings), true)
        // 让异步表情加载任务进入挂起态，并验证同一 URL 去重仅发起一次加载
        let loadWaitDeadline = ContinuousClock.now + .seconds(1)
        while emoteStore.loadCount == 0, ContinuousClock.now < loadWaitDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(emoteStore.loadCount, 1)
        let greenEmote = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { _ in
            UIColor.systemGreen.setFill()
            UIBezierPath(rect: CGRect(x: 0, y: 0, width: 40, height: 40)).fill()
        }
        emoteStore.completeLoad(for: emoteURL, image: greenEmote)
        let refreshDeadline = ContinuousClock.now + .seconds(1)
        while view.debugCachedTextHasMissingEmotes(for: firstItem, settings: settings) != false,
            ContinuousClock.now < refreshDeadline
        { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(view.debugCachedTextHasMissingEmotes(for: firstItem, settings: settings), false)
        let refreshedCGImage = try XCTUnwrap(view.debugActiveBulletContents(for: "em-1"))
        let refreshedPNG = try XCTUnwrap(UIImage(cgImage: refreshedCGImage).pngData())
        XCTAssertNotEqual(placeholderPNG, refreshedPNG, "表情下载完成后正在飞行的弹幕图层位图应替换为真实表情")
        let syncBeforeSecond = view.debugSynchronousTextRasterizationCount
        view.debugScheduleForTesting(at: 1.5)
        XCTAssertNotNil(view.debugActiveBulletContents(for: "em-2"))
        XCTAssertEqual(view.debugSynchronousTextRasterizationCount, syncBeforeSecond, "后续同文案表情弹幕应直接命中完整缓存")
        XCTAssertEqual(emoteStore.loadCount, 1)
    }
    func testBackgroundPrewarmPopulatesUpcomingTextCacheOffMainThread() async throws {
        let (view, window) = try makeAttachedView(width: 430, height: 242)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        let currentItem = DanmakuItem(id: "now-1", time: 0.3, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "当前弹幕")
        let upcomingItem = DanmakuItem(
            id: "future-1", time: 3.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "即将出场的预热弹幕")
        let settings = DanmakuSettings()
        view.apply(configuration: Self.configuration(items: [currentItem, upcomingItem], settings: settings))
        // 清空仅触发 schedule(at: 0) 时的统计基线，验证 futureItem 完全由后台预热写入 textCache
        view.debugScheduleForTesting(at: 0)
        let deadline = ContinuousClock.now + .seconds(2)
        while !view.debugIsTextCached(for: upcomingItem, settings: settings), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(view.debugIsTextCached(for: upcomingItem, settings: settings))
        XCTAssertGreaterThanOrEqual(view.debugBackgroundPrewarmRasterizationCount, 1)
        let syncBeforeFuture = view.debugSynchronousTextRasterizationCount
        view.debugScheduleForTesting(at: 2.0)
        XCTAssertNotNil(view.debugActiveBulletContents(for: "future-1"))
        XCTAssertEqual(view.debugSynchronousTextRasterizationCount, syncBeforeFuture, "后台预光栅化命中后，主线程物化不应再次同步生成位图")
    }
    func testLinearRecycleExpiredLayersCompactsRemainingEntriesInOrder() throws {
        let (view, window) = try makeAttachedView(width: 430, height: 242)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        // t=0.2 top (4.2s -> 结束 4.4) 与 t=0.3 top (4.2s -> 结束 4.5) 间插入一条长生命周期滚动弹幕，
        // 并在 1.6s 再放一条 top (结束 5.8)，验证单次线性压缩能正确回收已过期条目并保留其余在飞条目。
        let shortTopA = DanmakuItem(id: "short-a", time: 0.2, mode: 5, fontSize: 25, color: 0xFFFFFF, text: "早结束A")
        let longScroll = DanmakuItem(
            id: "long-scroll", time: 0.25, mode: 1, fontSize: 25, color: 0xFFFFFF,
            text: String(repeating: "这是一条非常长的滚动弹幕文本", count: 8))
        let shortBottomB = DanmakuItem(id: "short-b", time: 0.3, mode: 4, fontSize: 25, color: 0xFFFFFF, text: "早结束B")
        let laterTopC = DanmakuItem(id: "later-c", time: 1.6, mode: 5, fontSize: 25, color: 0xFFFFFF, text: "晚结束C")
        let settings = DanmakuSettings()
        view.apply(
            configuration: Self.configuration(
                items: [shortTopA, longScroll, shortBottomB, laterTopC], settings: settings))
        view.debugScheduleForTesting(at: 0)
        XCTAssertEqual(view.activeDanmakuCount, 4)
        // 到 4.8s 时（超过 4.4+0.2 与 4.5+0.2），short-a 与 short-b 应已被回收入池，而 long-scroll 与 later-c 仍存活
        view.debugScheduleForTesting(at: 4.8)
        XCTAssertEqual(view.activeDanmakuCount, 2)
        XCTAssertEqual(view.pooledLayerCount, 2)
        XCTAssertNil(view.debugActiveBulletContents(for: "short-a"))
        XCTAssertNil(view.debugActiveBulletContents(for: "short-b"))
        XCTAssertNotNil(view.debugActiveBulletContents(for: "long-scroll"))
        XCTAssertNotNil(view.debugActiveBulletContents(for: "later-c"))
    }
    func testLiveMaxVisibleCountUpdateScalesBurstAdmissionBeyondLegacyFortyFourCap() throws {
        let (view, window) = try makeAttachedView(width: 900, height: 420)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        let burstItems = (0..<100).map { index in
            DanmakuItem(id: "burst-\(index)", time: 0.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "高能弹幕 \(index)")
        }
        let settingsLow = DanmakuSettings(
            danmakuKit: .init(displayArea: .full, allowsDanmakuOverlap: true, maxVisibleCount: 20))
        let expectedLow = DanmakuRenderPolicy.maximumActiveCount(
            width: 900, settings: settingsLow, rate: 1, loadShedding: false)
        view.apply(configuration: Self.configuration(items: burstItems, settings: settingsLow))
        XCTAssertEqual(view.activeDanmakuCount, expectedLow)
        let settingsMedium = DanmakuSettings(
            danmakuKit: .init(displayArea: .full, allowsDanmakuOverlap: true, maxVisibleCount: 80))
        let expectedMedium = DanmakuRenderPolicy.maximumActiveCount(
            width: 900, settings: settingsMedium, rate: 1, loadShedding: false)
        XCTAssertGreaterThan(expectedMedium, 44)
        XCTAssertGreaterThan(expectedMedium, expectedLow)
        view.apply(configuration: Self.configuration(items: burstItems, settings: settingsMedium))
        XCTAssertEqual(view.activeDanmakuCount, expectedMedium)
        let settingsUnlimited = DanmakuSettings(
            danmakuKit: .init(
                displayArea: .full, allowsDanmakuOverlap: true,
                maxVisibleCount: DanmakuKitRenderSettings.unlimitedVisibleCountValue))
        view.apply(configuration: Self.configuration(items: burstItems, settings: settingsUnlimited))
        XCTAssertEqual(view.activeDanmakuCount, 100)
    }
    func testTimeJumpNotificationWithoutActualSeekDoesNotClearActiveDanmaku() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let item = AVPlayerItem(url: URL(string: "https://example.invalid/danmaku-pause-resume.m4s")!)
        let player = AVPlayer(playerItem: item)
        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: 430, height: 242))
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(view)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        view.attachPlaybackPlayer(player)
        let items = [
            DanmakuItem(id: "keep-1", time: 0.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "暂停后保留一"),
            DanmakuItem(id: "keep-2", time: 0.6, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "暂停后保留二"),
        ]
        view.apply(configuration: Self.configuration(items: items, settings: DanmakuSettings()))
        XCTAssertEqual(view.activeDanmakuCount, 2)
        XCTAssertEqual(view.pooledLayerCount, 0)
        // 模拟 AVPlayer 暂停/恢复播放时发出但媒体时间并未跳变的 AVPlayerItemTimeJumped 通知
        NotificationCenter.default.post(name: .AVPlayerItemTimeJumped, object: item)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(view.activeDanmakuCount, 2)
        XCTAssertEqual(view.pooledLayerCount, 0, "未发生实际进度跳变时不得回收清屏现有弹幕图层")
    }
    func testProtobufParserDecodesVIPColorfulField24AndRendersNonWhiteGradientBitmap() throws {
        func appendVarint(_ value: UInt64, to bytes: inout [UInt8]) {
            var remaining = value
            while remaining >= 0x80 {
                bytes.append(UInt8((remaining & 0x7F) | 0x80))
                remaining >>= 7
            }
            bytes.append(UInt8(remaining))
        }
        func appendFieldVarint(_ field: UInt64, _ value: UInt64, to bytes: inout [UInt8]) {
            appendVarint((field << 3) | 0, to: &bytes)
            appendVarint(value, to: &bytes)
        }
        func appendFieldBytes(_ field: UInt64, _ payload: [UInt8], to bytes: inout [UInt8]) {
            appendVarint((field << 3) | 2, to: &bytes)
            appendVarint(UInt64(payload.count), to: &bytes)
            bytes.append(contentsOf: payload)
        }
        var elem: [UInt8] = []
        appendFieldVarint(2, 200, to: &elem)  // progress = 0.2s
        appendFieldVarint(3, 1, to: &elem)  // mode = scroll
        appendFieldVarint(4, 25, to: &elem)  // fontSize = 25
        appendFieldVarint(5, 0xFFFFFF, to: &elem)  // color = white
        appendFieldBytes(7, Array("大会员渐变弹幕".utf8), to: &elem)
        appendFieldVarint(24, 60_001, to: &elem)  // DmColorfulType.VipGradualColor
        var reply: [UInt8] = []
        appendFieldBytes(1, elem, to: &reply)
        let parsed = try DanmakuSegmentProtobufParser(cid: 100, segmentIndex: 1).parse(data: Data(reply))
        XCTAssertEqual(parsed.count, 1)
        let vipItem = try XCTUnwrap(parsed.first)
        XCTAssertEqual(vipItem.colorful, 60_001)
        XCTAssertTrue(vipItem.isVIPGradientColorful)
        let plainWhiteItem = DanmakuItem(
            id: "plain-white", time: 0.4, mode: 1, fontSize: 25, color: 0xFFFFFF, colorful: 0, text: "大会员渐变弹幕")
        let (view, window) = try makeAttachedView(width: 430, height: 242)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        view.apply(configuration: Self.configuration(items: [vipItem, plainWhiteItem], settings: DanmakuSettings()))
        let vipImage = try XCTUnwrap(view.debugActiveBulletContents(for: vipItem.id))
        let whiteImage = try XCTUnwrap(view.debugActiveBulletContents(for: plainWhiteItem.id))
        let vipPNG = try XCTUnwrap(UIImage(cgImage: vipImage).pngData())
        let whitePNG = try XCTUnwrap(UIImage(cgImage: whiteImage).pngData())
        XCTAssertNotEqual(vipPNG, whitePNG, "大会员渐变弹幕应绘制彩色渐变位图而非纯白色文字")
    }
    func testOrientationGeometryChangePreservesInFlightDanmaku() async throws {
        let (view, window) = try makeAttachedView(width: 393, height: 221)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        let items = [
            DanmakuItem(id: "rot-scroll", time: 0.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "横竖屏连续滚动弹幕"),
            DanmakuItem(id: "rot-top", time: 0.5, mode: 5, fontSize: 25, color: 0xFFFFFF, text: "横竖屏连续顶部弹幕"),
        ]
        view.apply(
            configuration: DanmakuOverlayConfiguration(
                items: items, itemsRevision: 1, currentTime: 0, isPlaying: true, playbackRate: 1, isEnabled: true,
                hasPresentedPlayback: true, isLoadShedding: false, settings: DanmakuSettings(), topInset: 8,
                bottomInset: 54))
        XCTAssertEqual(view.activeDanmakuCount, 2)
        let originalBeginTimes = view.debugScrollAnimationBeginTimes
        XCTAssertEqual(originalBeginTimes.count, 1)
        // 模拟旋转到横屏：inset 与 bounds 尺寸均变化，且走过 0.08s 布局防抖。
        view.setLayoutTransitioning(true)
        view.frame = CGRect(x: 0, y: 0, width: 852, height: 393)
        view.layoutIfNeeded()
        view.apply(
            configuration: DanmakuOverlayConfiguration(
                items: items, itemsRevision: 1, currentTime: 0, isPlaying: true, playbackRate: 1, isEnabled: true,
                hasPresentedPlayback: true, isLoadShedding: false, settings: DanmakuSettings(), topInset: 0,
                bottomInset: 84))
        view.setLayoutTransitioning(false)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(view.activeDanmakuCount, 2, "横竖屏切换不应清屏重置在途弹幕")
        XCTAssertEqual(view.debugScrollAnimationBeginTimes, originalBeginTimes, "重映射应保持原动画 beginTime")
    }
    func testLaneAllocatorMarkPreventsCollisionsAfterRemap() {
        var allocator = DanmakuSyncLaneAllocator(laneCount: 2)
        allocator.markScrollingLane(0, reusableAt: 5.0)
        allocator.markTopLane(0, freeAt: 4.0)
        allocator.markBottomLane(0, freeAt: 4.0)
        XCTAssertEqual(allocator.reserveScrollingLane(at: 1.0, reusableAt: 6.0, allowsOverlap: false), 1)
        XCTAssertEqual(allocator.reserveTopLane(at: 1.0, duration: 4.0, allowsOverlap: false), 1)
        XCTAssertEqual(allocator.reserveBottomLane(at: 1.0, duration: 4.0, allowsOverlap: false), 1)
    }
    func testTogglingBlockColorfulImmediatelyRemovesActiveColoredDanmaku() throws {
        let (view, window) = try makeAttachedView(width: 430, height: 242)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        let whiteItem = DanmakuItem(id: "sync-white", time: 0.2, mode: 1, fontSize: 25, color: 0xFF_FF_FF, text: "白色弹幕")
        let redItem = DanmakuItem(id: "sync-red", time: 0.3, mode: 1, fontSize: 25, color: 0xFE_03_02, text: "红色弹幕")
        let vipItem = DanmakuItem(
            id: "sync-vip", time: 0.4, mode: 1, fontSize: 25, color: 0xFF_FF_FF,
            colorful: DanmakuItem.vipGradualColorType, text: "渐变弹幕")
        let items = [whiteItem, redItem, vipItem]
        var settings = DanmakuSettings.default
        view.apply(configuration: Self.configuration(items: items, settings: settings))
        XCTAssertEqual(view.activeDanmakuCount, 3)
        settings.danmakuKit.blocksColorful = true
        view.apply(configuration: Self.configuration(items: items, settings: settings))
        XCTAssertEqual(view.activeDanmakuCount, 1)
        XCTAssertNotNil(view.debugActiveBulletContents(for: whiteItem.id))
        XCTAssertNil(view.debugActiveBulletContents(for: redItem.id))
        XCTAssertNil(view.debugActiveBulletContents(for: vipItem.id))
        settings.danmakuKit.blocksColorful = false
        view.apply(configuration: Self.configuration(items: items, settings: settings))
        XCTAssertEqual(view.activeDanmakuCount, 3)
    }
    // MARK: Helpers
    private func makeAttachedView(width: CGFloat, height: CGFloat) throws -> (DanmakuSynchronizedLayerView, UIWindow) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let item = AVPlayerItem(url: URL(string: "https://example.invalid/danmaku-sync-probe.m4s")!)
        let player = AVPlayer(playerItem: item)
        retainedPlayers.append(player)
        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: width, height: height))
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(view)
        view.attachPlaybackPlayer(player)
        return (view, window)
    }
    private static func configuration(items: [DanmakuItem], settings: DanmakuSettings) -> DanmakuOverlayConfiguration {
        DanmakuOverlayConfiguration(
            items: items, itemsRevision: 1, currentTime: 0, isPlaying: true, playbackRate: 1, isEnabled: true,
            hasPresentedPlayback: true, isLoadShedding: false, settings: settings, topInset: 0, bottomInset: 0)
    }
    func testMergedByIdLinearMergeDeduplicatesAndPreservesOrder() {
        let current = [
            DanmakuItem(id: "1", time: 1.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "A"),
            DanmakuItem(id: "3", time: 3.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "C"),
        ]
        let incoming = [
            DanmakuItem(id: "2", time: 2.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "B"),
            DanmakuItem(id: "3", time: 3.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "C-dup"),
            DanmakuItem(id: "4", time: 4.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "D"),
        ]
        let merged = DanmakuSynchronizedLayerView.mergedById(current: current, incoming: incoming)
        XCTAssertEqual(merged.map(\.id), ["1", "2", "3", "4"])
        XCTAssertEqual(merged[2].text, "C")
    }
    func testDanmakuOverlayStateEffectiveVisibilityGatesPortraitHiddenAndPiP() {
        let state = VideoDetailDanmakuOverlayState()
        state.updateSnapshot {
            $0.isEnabled = true
            $0.settings.hidesInPortrait = true
            $0.isPictureInPictureActive = false
        }
        state.setUsesLandscapePlaybackChrome(false)
        XCTAssertFalse(state.isEffectivelyVisible)
        state.setUsesLandscapePlaybackChrome(true)
        XCTAssertTrue(state.isEffectivelyVisible)
        state.updateSnapshot { $0.isPictureInPictureActive = true }
        XCTAssertFalse(state.isEffectivelyVisible)
    }
    func testDanmakuSegmentParserZeroCopyRangeDecodesMultiElementSegment() throws {
        func encodeVarint(_ value: UInt64) -> [UInt8] {
            var v = value
            var out: [UInt8] = []
            while true {
                let byte = UInt8(v & 0x7F)
                v >>= 7
                if v == 0 {
                    out.append(byte)
                    break
                } else { out.append(byte | 0x80) }
            }
            return out
        }
        func encodeStringField(_ field: UInt64, _ string: String) -> [UInt8] {
            let utf8 = Array(string.utf8)
            return encodeVarint((field << 3) | 2) + encodeVarint(UInt64(utf8.count)) + utf8
        }
        func encodeVarintField(_ field: UInt64, _ value: UInt64) -> [UInt8] {
            encodeVarint(field << 3) + encodeVarint(value)
        }
        let elem1 =
            encodeVarintField(1, 101) + encodeVarintField(2, 2_500) + encodeVarintField(3, 1) + encodeVarintField(4, 25)
            + encodeVarintField(5, 0xFF0000) + encodeStringField(7, "第一条弹幕")
        let elem2 =
            encodeVarintField(2, 5_000) + encodeVarintField(3, 5) + encodeStringField(12, "custom-id")
            + encodeStringField(7, "第二条弹幕")
        var packet: [UInt8] = []
        for elem in [elem1, elem2] {
            packet.append(contentsOf: encodeVarint((1 << 3) | 2))
            packet.append(contentsOf: encodeVarint(UInt64(elem.count)))
            packet.append(contentsOf: elem)
        }
        packet.append(contentsOf: encodeVarintField(2, 1))
        let parser = DanmakuSegmentProtobufParser(cid: 42, segmentIndex: 1)
        let parsed = try parser.parseResult(data: Data(packet))
        XCTAssertEqual(parsed.state, 1)
        XCTAssertEqual(parsed.items.count, 2)
        XCTAssertEqual(parsed.items[0].id, "42-seg1-101")
        XCTAssertEqual(parsed.items[0].time, 2.5, accuracy: 0.001)
        XCTAssertEqual(parsed.items[0].text, "第一条弹幕")
        XCTAssertEqual(parsed.items[1].id, "42-seg1-custom-id")
        XCTAssertEqual(parsed.items[1].mode, 5)
        XCTAssertEqual(parsed.items[1].text, "第二条弹幕")
    }
    // MARK: Standalone Live Clock
    func testStandaloneClockMaterializesIncrementalLiveBatchesWithoutDroppingSubsequentItems() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: 746, height: 440))
        view.setClockMode(.standalone)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(view)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        view.layoutIfNeeded()
        let settings = DanmakuSettings(
            hidesInPortrait: false,
            danmakuKit: DanmakuKitRenderSettings(
                displayArea: DanmakuDisplayArea(fraction: 0.5), allowsDanmakuOverlap: false))
        // 模拟直播 150ms 合批窗口：每条新弹幕到达时其 item.time 已经略小于当前时钟。
        let item1 = DanmakuItem(id: "live-1", time: 10.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "第一批弹幕")
        view.apply(
            configuration: DanmakuOverlayConfiguration(
                items: [item1], itemsRevision: 1, currentTime: 10.16, isPlaying: true, playbackRate: 1, isEnabled: true,
                hasPresentedPlayback: true, isLoadShedding: false, settings: settings, topInset: 28, bottomInset: 84))
        XCTAssertTrue(view.isStandaloneClockInstalled)
        XCTAssertFalse(view.isSyncLayerInstalled)
        XCTAssertEqual(view.activeDanmakuCount, 1)
        let item2 = DanmakuItem(id: "live-2", time: 10.4, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "第二批弹幕")
        view.apply(
            configuration: DanmakuOverlayConfiguration(
                items: [item1, item2], itemsRevision: 2, currentTime: 10.56, isPlaying: true, playbackRate: 1,
                isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false, settings: settings, topInset: 28,
                bottomInset: 84))
        XCTAssertEqual(view.activeDanmakuCount, 2, "第二批滞后 160ms 的直播弹幕应立即入场且保留前一批")
        let item3 = DanmakuItem(id: "live-3", time: 10.8, mode: 5, fontSize: 25, color: 0xFACC15, text: "第三批SC")
        view.apply(
            configuration: DanmakuOverlayConfiguration(
                items: [item1, item2, item3], itemsRevision: 3, currentTime: 10.96, isPlaying: true, playbackRate: 1,
                isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false, settings: settings, topInset: 28,
                bottomInset: 84))
        XCTAssertEqual(view.activeDanmakuCount, 3, "后续增量直播弹幕均应持续入场")
    }
    func testStandaloneClockPortraitHiddenToLandscapeEnableReceivesNewLiveItems() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: 432, height: 247))
        view.setClockMode(.standalone)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(view)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        view.layoutIfNeeded()
        let settings = DanmakuSettings(
            hidesInPortrait: true,
            danmakuKit: DanmakuKitRenderSettings(displayArea: DanmakuDisplayArea(fraction: 0.1), trackHeight: 60))
        let oldPortraitItem = DanmakuItem(id: "old", time: 2.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "竖屏旧弹幕")
        // 竖屏隐藏态：isEnabled = false
        view.apply(
            configuration: DanmakuOverlayConfiguration(
                items: [oldPortraitItem], itemsRevision: 1, currentTime: 15.0, isPlaying: true, playbackRate: 1,
                isEnabled: false, hasPresentedPlayback: true, isLoadShedding: false, settings: settings, topInset: 8,
                bottomInset: 54))
        XCTAssertFalse(view.isStandaloneClockInstalled)
        XCTAssertEqual(view.activeDanmakuCount, 0)
        // 切至横屏并启用弹幕（窄显示区也至少保留 1 条可用泳道）
        view.frame = CGRect(x: 0, y: 0, width: 746, height: 440)
        view.layoutIfNeeded()
        view.apply(
            configuration: DanmakuOverlayConfiguration(
                items: [oldPortraitItem], itemsRevision: 1, currentTime: 15.2, isPlaying: true, playbackRate: 1,
                isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false, settings: settings, topInset: 28,
                bottomInset: 84))
        XCTAssertTrue(view.isStandaloneClockInstalled)
        XCTAssertEqual(view.debugScrollLaneCount, 1)
        XCTAssertEqual(view.activeDanmakuCount, 0, "13 秒前的竖屏旧弹幕超过宽限不应重播")
        // 横屏后到达新的实时弹幕，必须立即物化上屏
        let freshLandscapeItem = DanmakuItem(
            id: "fresh", time: 15.4, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "横屏新弹幕")
        view.apply(
            configuration: DanmakuOverlayConfiguration(
                items: [oldPortraitItem, freshLandscapeItem], itemsRevision: 2, currentTime: 15.56, isPlaying: true,
                playbackRate: 1, isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false, settings: settings,
                topInset: 28, bottomInset: 84))
        XCTAssertEqual(view.activeDanmakuCount, 1)
        XCTAssertNotNil(view.debugActiveBulletContents(for: freshLandscapeItem.id))
    }
    func testStandaloneClockPauseResumeAndDiscontinuousJumpSyncLayerTiming() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: 746, height: 440))
        view.setClockMode(.standalone)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(view)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        view.layoutIfNeeded()
        let item0 = DanmakuItem(id: "loop-0", time: 0.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "开头弹幕")
        let item10 = DanmakuItem(id: "loop-10", time: 10.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "十秒弹幕")
        view.apply(
            configuration: DanmakuOverlayConfiguration(
                items: [item0, item10], itemsRevision: 1, currentTime: 10.1, isPlaying: true, playbackRate: 1,
                isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
                settings: DanmakuSettings(hidesInPortrait: false), topInset: 28, bottomInset: 84))
        let clockLayer = try XCTUnwrap(view.debugStandaloneClockLayer)
        XCTAssertEqual(clockLayer.speed, 1)
        let localNow = clockLayer.convertTime(CACurrentMediaTime(), from: nil)
        XCTAssertEqual(localNow, 10.1, accuracy: 0.2)
        XCTAssertEqual(view.activeDanmakuCount, 1)
        // 暂停：时钟层冻结
        view.apply(
            configuration: DanmakuOverlayConfiguration(
                items: [item0, item10], itemsRevision: 1, currentTime: 10.1, isPlaying: false, playbackRate: 1,
                isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
                settings: DanmakuSettings(hidesInPortrait: false), topInset: 28, bottomInset: 84))
        XCTAssertEqual(clockLayer.speed, 0)
        // 恢复播放
        view.apply(
            configuration: DanmakuOverlayConfiguration(
                items: [item0, item10], itemsRevision: 1, currentTime: 10.1, isPlaying: true, playbackRate: 1,
                isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
                settings: DanmakuSettings(hidesInPortrait: false), topInset: 28, bottomInset: 84))
        XCTAssertEqual(clockLayer.speed, 1)
        // 不连续回跳（如夹具循环 12 -> 0）：重同步并重新物化开头弹幕
        view.apply(
            configuration: DanmakuOverlayConfiguration(
                items: [item0, item10], itemsRevision: 1, currentTime: 0.0, isPlaying: true, playbackRate: 1,
                isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
                settings: DanmakuSettings(hidesInPortrait: false), topInset: 28, bottomInset: 84))
        XCTAssertEqual(view.debugResolvedPlaybackTime, 0.0, accuracy: 0.15)
        XCTAssertNotNil(view.debugActiveBulletContents(for: item0.id))
    }
    func testStandaloneClockRendersLiveInlineEmoteAndHotSwapsLoadedImage() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: 746, height: 440))
        view.setClockMode(.standalone)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(view)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        view.layoutIfNeeded()
        let emoteURL = URL(string: "https://example.invalid/live-emote.png")!
        let loadedImage = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
        var cachedImages: [URL: UIImage] = [:]
        view.cachedEmoteImageProvider = { cachedImages[$0] }
        view.loadEmoteImageHandler = { url in
            cachedImages[url] = loadedImage
            return loadedImage
        }
        let emoteItem = DanmakuItem(
            id: "live-emote-1", time: 5.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "太强了[打call]",
            inlineEmotes: [
                "[打call]": BiliInlineEmote(token: "[打call]", url: emoteURL.absoluteString, width: 24, height: 24)
            ])
        view.apply(
            configuration: DanmakuOverlayConfiguration(
                items: [emoteItem], itemsRevision: 1, currentTime: 5.15, isPlaying: true, playbackRate: 1,
                isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
                settings: DanmakuSettings(hidesInPortrait: false), topInset: 28, bottomInset: 84))
        let beforeImage = try XCTUnwrap(view.debugActiveBulletContents(for: emoteItem.id))
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while view.debugActiveBulletContents(for: emoteItem.id) === beforeImage, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        XCTAssertTrue(view.debugActiveBulletContents(for: emoteItem.id) !== beforeImage, "直播内嵌表情图加载完成后应原地热替换弹幕位图")
    }
    // MARK: Frame Rate Policy & Viewport
    func testDanmakuFrameRatePolicyRespectsDisplayMaxAndConstraints() {
        XCTAssertEqual(
            DanmakuFrameRatePolicy.preferredFramesPerSecond(
                displayMaximum: 120, isLoadShedding: false, isLowPowerMode: false, isThermallyConstrained: false), 120)
        XCTAssertEqual(
            DanmakuFrameRatePolicy.preferredFramesPerSecond(
                displayMaximum: 60, isLoadShedding: false, isLowPowerMode: false, isThermallyConstrained: false), 60)
        XCTAssertEqual(
            DanmakuFrameRatePolicy.preferredFramesPerSecond(
                displayMaximum: 0, isLoadShedding: false, isLowPowerMode: false, isThermallyConstrained: false), 60)
        XCTAssertEqual(
            DanmakuFrameRatePolicy.preferredFramesPerSecond(
                displayMaximum: 144, isLoadShedding: false, isLowPowerMode: false, isThermallyConstrained: false), 120)
        XCTAssertEqual(
            DanmakuFrameRatePolicy.preferredFramesPerSecond(
                displayMaximum: 120, isLoadShedding: true, isLowPowerMode: false, isThermallyConstrained: false), 30)
        XCTAssertEqual(
            DanmakuFrameRatePolicy.preferredFramesPerSecond(
                displayMaximum: 120, isLoadShedding: false, isLowPowerMode: true, isThermallyConstrained: false), 30)
        XCTAssertEqual(
            DanmakuFrameRatePolicy.preferredFramesPerSecond(
                displayMaximum: 120, isLoadShedding: false, isLowPowerMode: false, isThermallyConstrained: true), 30)
        let scroll120 = DanmakuFrameRatePolicy.scrollingFrameRateRange(
            displayMaximum: 120, isLoadShedding: false, isLowPowerMode: false, isThermallyConstrained: false)
        XCTAssertEqual(scroll120.minimum, 120)
        XCTAssertEqual(scroll120.preferred, 120)
        XCTAssertEqual(scroll120.maximum, 120)
        let scrollCompact = DanmakuFrameRatePolicy.scrollingFrameRateRange(
            displayMaximum: 120, isLoadShedding: false, isLowPowerMode: false, isThermallyConstrained: false,
            isCompactInlineViewport: true)
        XCTAssertEqual(scrollCompact.minimum, 120)
        XCTAssertEqual(scrollCompact.preferred, 120)
        XCTAssertEqual(scrollCompact.maximum, 120)
        let scrollRequested60 = DanmakuFrameRatePolicy.scrollingFrameRateRange(
            displayMaximum: 120, requestedFrameRate: .fps60,
            isLoadShedding: false, isLowPowerMode: false, isThermallyConstrained: false)
        XCTAssertEqual(scrollRequested60, CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60))
        let scrollRequested90On60 = DanmakuFrameRatePolicy.scrollingFrameRateRange(
            displayMaximum: 60, requestedFrameRate: .fps90,
            isLoadShedding: false, isLowPowerMode: false, isThermallyConstrained: false)
        XCTAssertEqual(scrollRequested90On60, CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60))
        let scrollLoadShed = DanmakuFrameRatePolicy.scrollingFrameRateRange(
            displayMaximum: 120, isLoadShedding: true, isLowPowerMode: false, isThermallyConstrained: false)
        XCTAssertEqual(scrollLoadShed.minimum, 30)
        XCTAssertEqual(scrollLoadShed.preferred, 30)
        XCTAssertEqual(scrollLoadShed.maximum, 30)
        let static120 = DanmakuFrameRatePolicy.staticFrameRateRange(
            displayMaximum: 120, isLoadShedding: false, isLowPowerMode: false, isThermallyConstrained: false)
        XCTAssertEqual(static120, CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120))
        let static60 = DanmakuFrameRatePolicy.staticFrameRateRange(
            displayMaximum: 120, requestedFrameRate: .fps60,
            isLoadShedding: false, isLowPowerMode: false, isThermallyConstrained: false)
        XCTAssertEqual(static60, CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60))
        let staticLoadShed = DanmakuFrameRatePolicy.staticFrameRateRange(
            displayMaximum: 120, isLoadShedding: true, isLowPowerMode: false, isThermallyConstrained: false)
        XCTAssertEqual(staticLoadShed.minimum, 30)
        XCTAssertEqual(staticLoadShed.preferred, 30)
        XCTAssertEqual(staticLoadShed.maximum, 30)
    }
    func testVideoViewportAspectFitScrollingCanvasAndFullscreenInsets() {
        let letterboxBounds = CGRect(x: 12, y: 24, width: 500, height: 900)
        let fitted = DanmakuVideoViewport.aspectFit(in: letterboxBounds, aspectRatio: 16.0 / 9.0)
        XCTAssertEqual(fitted.minX, 12, accuracy: 0.001)
        XCTAssertEqual(fitted.minY, 24 + (900 - 500 / (16.0 / 9.0)) / 2, accuracy: 0.001)
        XCTAssertEqual(fitted.width, 500, accuracy: 0.001)
        XCTAssertEqual(fitted.height, 500 / (16.0 / 9.0), accuracy: 0.001)
        XCTAssertEqual(DanmakuVideoViewport.scrollingCanvas(in: letterboxBounds, aspectRatio: 16.0 / 9.0), fitted)
        let pillarboxBounds = CGRect(x: 12, y: 24, width: 900, height: 400)
        XCTAssertEqual(
            DanmakuVideoViewport.scrollingCanvas(in: pillarboxBounds, aspectRatio: 16.0 / 9.0), pillarboxBounds)
        for invalid in [nil, CGFloat.nan, 0, -1] as [CGFloat?] {
            XCTAssertEqual(DanmakuVideoViewport.aspectFit(in: pillarboxBounds, aspectRatio: invalid), pillarboxBounds)
            XCTAssertEqual(
                DanmakuVideoViewport.scrollingCanvas(in: pillarboxBounds, aspectRatio: invalid), pillarboxBounds)
        }
        let screenSize = CGSize(width: 440, height: 956)
        let nineSixteenHeight = screenSize.width * 16.0 / 9.0
        let expectedInset = (screenSize.height - nineSixteenHeight) / 2
        let portraitInsets = DanmakuVideoViewport.fullscreenContentInsets(
            in: screenSize, videoAspectRatio: 9.0 / 16.0, isPortraitFullscreen: true)
        XCTAssertEqual(portraitInsets.top, expectedInset, accuracy: 0.01)
        XCTAssertEqual(portraitInsets.bottom, expectedInset, accuracy: 0.01)
        XCTAssertEqual(portraitInsets.leading, 0, accuracy: 0.01)
        XCTAssertEqual(portraitInsets.trailing, 0, accuracy: 0.01)
        let syncView = DanmakuSynchronizedLayerView(frame: CGRect(origin: .zero, size: screenSize))
        syncView.apply(
            configuration: DanmakuOverlayConfiguration(
                items: [], itemsRevision: 1, currentTime: 0, isPlaying: false, playbackRate: 1, isEnabled: true,
                hasPresentedPlayback: true, isLoadShedding: false,
                settings: DanmakuSettings(
                    hidesInPortrait: false,
                    danmakuKit: DanmakuKitRenderSettings(displayArea: .full, allowsDanmakuOverlap: true)), topInset: 8,
                bottomInset: 84, videoAspectRatio: 9.0 / 16.0))
        XCTAssertEqual(syncView.debugContentFrameHeight, nineSixteenHeight - 8 - 84, accuracy: 0.5)
    }
    func testContainerDisablesGroupOpacityAndFlattensBulletSublayers() throws {
        let (view, window) = try makeAttachedView(width: 430, height: 242)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        let items = [
            DanmakuItem(id: "flat-1", time: 0.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "扁平图层一"),
            DanmakuItem(id: "flat-2", time: 0.3, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "扁平图层二"),
        ]
        view.apply(configuration: Self.configuration(items: items, settings: DanmakuSettings()))
        XCTAssertEqual(view.activeDanmakuCount, 2)
        XCTAssertFalse(view.layer.allowsGroupOpacity)
        XCTAssertEqual(view.debugTimelineAllowsGroupOpacity, false)
        XCTAssertEqual(view.debugContainerAllowsGroupOpacity, false)
        XCTAssertEqual(view.debugFirstActiveBulletSublayerCount, 0)
    }
    func testStreamingPrewarmSurvivesRepeatedSchedulerTicksWithoutCancellingInFlightWork() async throws {
        let (view, window) = try makeAttachedView(width: 430, height: 242)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        let upcomingItems = (0..<20).map { index in
            DanmakuItem(
                id: "stream-\(index)", time: 3.0 + Double(index) * 0.15, mode: 1, fontSize: 25,
                color: 0xFFFFFF, text: "流式预热弹幕 \(index)")
        }
        let settings = DanmakuSettings()
        view.apply(configuration: Self.configuration(items: upcomingItems, settings: settings))
        view.debugScheduleForTesting(at: 0.0)
        view.debugScheduleForTesting(at: 0.1)
        view.debugScheduleForTesting(at: 0.2)
        view.debugScheduleForTesting(at: 0.3)
        let deadline = ContinuousClock.now + .seconds(2)
        while upcomingItems.contains(where: { !view.debugIsTextCached(for: $0, settings: settings) }),
            ContinuousClock.now < deadline
        {
            try await Task.sleep(for: .milliseconds(10))
        }
        for item in upcomingItems {
            XCTAssertTrue(view.debugIsTextCached(for: item, settings: settings), "预热条目 \(item.id) 应在连续调度拍后仍完成入库")
        }
        let syncBefore = view.debugSynchronousTextRasterizationCount
        view.debugScheduleForTesting(at: 5.0)
        XCTAssertEqual(view.debugSynchronousTextRasterizationCount, syncBefore, "流式预热命中后入场不得再触发同步光栅化")
    }
    func testLiveBatchPrewarmPopulatesSharedCacheBeforeStandaloneMaterialization() async throws {
        DanmakuSharedTextGlyphCache.removeAll()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let screenBounds = scene.screen.bounds
        let settings = DanmakuSettings(hidesInPortrait: false)
        let store = LiveDanmakuRenderStore(
            isEnabled: true, settings: settings, diagnostics: LiveDanmakuDiagnosticSnapshot(roomID: 999))
        let liveItems = [
            DanmakuItem(id: "live-pre-1", time: 1.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "直播预热弹幕甲"),
            DanmakuItem(id: "live-pre-2", time: 1.05, mode: 1, fontSize: 25, color: 0xFFAA02, text: "直播预热弹幕乙"),
        ]
        store.appendItems(liveItems, retainingLimit: 20)
        try await Task.sleep(nanoseconds: LivePlaybackPolicy.danmakuRenderBatchWindowNanoseconds + 250_000_000)
        XCTAssertEqual(store.items.count, 2)
        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: screenBounds.width, height: 400))
        view.setClockMode(.standalone)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(view)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
            DanmakuSharedTextGlyphCache.removeAll()
        }
        view.layoutIfNeeded()
        view.apply(
            configuration: DanmakuOverlayConfiguration(
                items: store.items, itemsRevision: store.itemsRevision, currentTime: 1.1, isPlaying: true,
                playbackRate: 1, isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
                settings: settings, topInset: 8, bottomInset: 54))
        XCTAssertEqual(view.activeDanmakuCount, 2)
        XCTAssertEqual(view.debugSynchronousTextRasterizationCount, 0, "直播弹幕在 150ms 合批窗口内完成共享预热后上屏应零同步光栅化")
    }
    func testPlainTextCoreTextRendersCrispBlackOutlineAndPixelAlignedTrack() throws {
        let (view, window) = try makeAttachedView(width: 844, height: 390)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        let screenScale = max(window.windowScene?.screen.scale ?? 3, 1)
        let whiteItem = DanmakuItem(
            id: "sharp-white", time: 0.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "因为今天哈萨克斯坦是周末")
        let vipItem = DanmakuItem(
            id: "sharp-vip", time: 0.25, mode: 1, fontSize: 25, color: 0xFFFFFF, colorful: 60001, text: "VIP高能弹幕")
        let darkItem = DanmakuItem(
            id: "sharp-dark", time: 0.3, mode: 1, fontSize: 25, color: 0x000000, text: "暗色弹幕")
        view.apply(configuration: Self.configuration(
            items: [whiteItem, vipItem, darkItem], settings: DanmakuSettings(hidesInPortrait: false)))

        let whiteImage = try XCTUnwrap(view.debugActiveBulletContents(for: whiteItem.id))
        let whiteFrame = try XCTUnwrap(view.debugActiveBulletFrame(for: whiteItem.id))
        XCTAssertEqual(CGFloat(whiteImage.width), whiteFrame.width * screenScale, accuracy: 0.5)
        XCTAssertEqual(CGFloat(whiteImage.height), whiteFrame.height * screenScale, accuracy: 0.5)
        XCTAssertEqual(whiteFrame.minY * screenScale, (whiteFrame.minY * screenScale).rounded(), accuracy: 0.01)

        let whitePixels = try Self.rgbaBytes(for: whiteImage)
        var opaqueWhiteCount = 0
        var blackOutlineCount = 0
        for offset in stride(from: 0, to: whitePixels.count, by: 4) {
            let r = whitePixels[offset]
            let g = whitePixels[offset + 1]
            let b = whitePixels[offset + 2]
            let a = whitePixels[offset + 3]
            if a >= 230 && r >= 230 && g >= 230 && b >= 230 { opaqueWhiteCount += 1 }
            if a >= 70 && r <= 35 && g <= 35 && b <= 35 { blackOutlineCount += 1 }
        }
        XCTAssertGreaterThan(opaqueWhiteCount, 200, "白色弹幕内部应保持高亮度白色填充像素")
        XCTAssertGreaterThan(blackOutlineCount, 100, "白色弹幕外围必须存在深黑色描边像素")

        let vipImage = try XCTUnwrap(view.debugActiveBulletContents(for: vipItem.id))
        let vipPixels = try Self.rgbaBytes(for: vipImage)
        var vipOutlineCount = 0
        var vipGradientCount = 0
        for offset in stride(from: 0, to: vipPixels.count, by: 4) {
            let r = vipPixels[offset]
            let g = vipPixels[offset + 1]
            let b = vipPixels[offset + 2]
            let a = vipPixels[offset + 3]
            if a >= 70 && r <= 35 && g <= 35 && b <= 35 { vipOutlineCount += 1 }
            if a >= 220 && r >= 200 && g >= 80 && g <= 230 && b <= 180 { vipGradientCount += 1 }
        }
        XCTAssertGreaterThan(vipOutlineCount, 50, "VIP 渐变弹幕外围应存在黑色描边像素")
        XCTAssertGreaterThan(vipGradientCount, 50, "VIP 渐变弹幕内部应保留彩色渐变填充像素")

        let darkImage = try XCTUnwrap(view.debugActiveBulletContents(for: darkItem.id))
        let darkPixels = try Self.rgbaBytes(for: darkImage)
        var lightOutlineCount = 0
        for offset in stride(from: 0, to: darkPixels.count, by: 4) {
            let r = darkPixels[offset]
            let g = darkPixels[offset + 1]
            let b = darkPixels[offset + 2]
            let a = darkPixels[offset + 3]
            if a >= 70 && Int(r) >= Int(a) - 25 && Int(g) >= Int(a) - 25 && Int(b) >= Int(a) - 25 { lightOutlineCount += 1 }
        }
        XCTAssertGreaterThan(lightOutlineCount, 50, "极暗文字弹幕应启用浅色反差描边")
    }
    func testSlidingWindowMergeFastPathAppendsTailAndDetectsNoOpOverlap() {
        let base = (0..<10).map { index in
            DanmakuItem(
                id: "win-\(index)", time: Double(index) * 0.5, mode: 1, fontSize: 25,
                color: 0xFFFFFF, text: "滑窗-\(index)")
        }
        let subset = Array(base[4..<10])
        let noOp = DanmakuSynchronizedLayerView.mergedByIdTrackingChanges(
            current: base, incoming: subset, incomingIsSortedUnique: true)
        XCTAssertFalse(noOp.didChange)
        XCTAssertEqual(noOp.items.map(\.id), base.map(\.id))

        let extended = Array(base[5..<10]) + (10..<14).map { index in
            DanmakuItem(
                id: "win-\(index)", time: Double(index) * 0.5, mode: 1, fontSize: 25,
                color: 0xFFFFFF, text: "滑窗-\(index)")
        }
        let sliding = DanmakuSynchronizedLayerView.mergedByIdTrackingChanges(
            current: base, incoming: extended, incomingIsSortedUnique: true)
        XCTAssertTrue(sliding.didChange)
        XCTAssertEqual(sliding.items.map(\.id), (0..<14).map { "win-\($0)" })

        let disjointTail = (14..<17).map { index in
            DanmakuItem(
                id: "win-\(index)", time: Double(index) * 0.5, mode: 1, fontSize: 25,
                color: 0xFFFFFF, text: "滑窗-\(index)")
        }
        let appended = DanmakuSynchronizedLayerView.mergedByIdTrackingChanges(
            current: sliding.items, incoming: disjointTail, incomingIsSortedUnique: true)
        XCTAssertTrue(appended.didChange)
        XCTAssertEqual(appended.items.map(\.id), (0..<17).map { "win-\($0)" })
    }
    func testSpeculativeBurstPacerSpreadsAheadPlacementsAndDrainsViaContinuation() async throws {
        let (view, window) = try makeAttachedView(width: 430, height: 242)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        let settings = DanmakuSettings(
            hidesInPortrait: false,
            danmakuKit: DanmakuKitRenderSettings(displayArea: .full, allowsDanmakuOverlap: true))
        let urgent = DanmakuItem(
            id: "burst-urgent", time: 0.1, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "紧急近场弹幕")
        let ahead = (0..<16).map { index in
            DanmakuItem(
                id: "burst-ahead-\(index)", time: 0.8 + Double(index) * 0.04, mode: 1, fontSize: 25,
                color: 0xFFFFFF, text: "前瞻爆量弹幕 \(index)")
        }
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [], itemsRevision: 1, currentTime: 0, isPlaying: false, playbackRate: 1, isEnabled: true,
            hasPresentedPlayback: true, isLoadShedding: false, settings: settings, topInset: 0, bottomInset: 0))
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [urgent] + ahead, itemsRevision: 2, currentTime: 0, isPlaying: true, playbackRate: 1,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false, settings: settings, topInset: 0,
            bottomInset: 0))
        view.debugTickSchedulerForTesting(at: 0)
        XCTAssertEqual(view.activeDanmakuCount, 9, "1条紧急弹幕不限流 + 单tick最多8条前瞻弹幕")

        try await Task.sleep(for: .milliseconds(120))
        XCTAssertGreaterThan(view.activeDanmakuCount, 9, "continuation 应继续分帧消化剩余前瞻弹幕")
        XCTAssertEqual(view.activeDanmakuCount, 17, "剩余前瞻弹幕应在数次 continuation 后全部上屏")
    }
    func testPooledBulletLayersDetachFromSyncSubtreeAndReattachOnReuse() throws {
        let (view, window) = try makeAttachedView(width: 430, height: 242)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        let settings = DanmakuSettings(
            hidesInPortrait: false,
            danmakuKit: DanmakuKitRenderSettings(displayArea: .full, allowsDanmakuOverlap: true))
        let items = [
            DanmakuItem(id: "pool-1", time: 0.1, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "池化一层"),
            DanmakuItem(id: "pool-2", time: 0.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "池化二层"),
            DanmakuItem(id: "pool-3", time: 0.3, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "池化三层"),
            DanmakuItem(id: "pool-4", time: 12.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "池化复用层"),
        ]
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: items, itemsRevision: 1, currentTime: 0, isPlaying: false, playbackRate: 1, isEnabled: true,
            hasPresentedPlayback: true, isLoadShedding: false, settings: settings, topInset: 0, bottomInset: 0))
        view.debugScheduleForTesting(at: 0.5)
        XCTAssertEqual(view.activeDanmakuCount, 3)
        XCTAssertEqual(view.debugContainerSublayerCount, 3)

        view.debugScheduleForTesting(at: 9.0)
        XCTAssertEqual(view.activeDanmakuCount, 0)
        XCTAssertEqual(view.pooledLayerCount, 3)
        XCTAssertEqual(view.debugContainerSublayerCount, 0)

        view.debugScheduleForTesting(at: 11.0)
        XCTAssertEqual(view.activeDanmakuCount, 1)
        XCTAssertEqual(view.pooledLayerCount, 2)
        XCTAssertEqual(view.debugContainerSublayerCount, 1)

        view.stop()
        XCTAssertEqual(view.debugContainerSublayerCount, 0)
    }
    func testDeferredEmotePrewarmIsNotSkippedByPrewarmHorizonCursor() async throws {
        let (view, window) = try makeAttachedView(width: 430, height: 242)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        let emoteURL = URL(string: "https://example.com/deferred-emote.png")!
        let emoteImage = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { ctx in
            UIColor.systemPink.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
        final class EmoteState: @unchecked Sendable {
            var isLoaded = false
        }
        let state = EmoteState()
        view.cachedEmoteImageProvider = { url in
            url == emoteURL && state.isLoaded ? emoteImage : nil
        }
        view.loadEmoteImageHandler = { url in
            try? await Task.sleep(for: .milliseconds(40))
            if url == emoteURL { state.isLoaded = true }
            return url == emoteURL ? emoteImage : nil
        }

        let emote = BiliInlineEmote(token: "[表情]", url: emoteURL.absoluteString, width: 24, height: 24)
        let items = [
            DanmakuItem(
                id: "emote-deferred-1", time: 4.0, mode: 1, fontSize: 25, color: 0xFFFFFF,
                text: "表情预热测试[表情]", inlineEmotes: ["[表情]": emote])
        ]
        let settings = DanmakuSettings()
        view.apply(configuration: Self.configuration(items: items, settings: settings))
        view.debugScheduleForTesting(at: 0.0)
        // 再次推进调度拍（模拟在表情下载完成前已扫过 0~8s 预热窗口）
        view.debugScheduleForTesting(at: 0.25)

        let deadline = ContinuousClock.now + .seconds(2)
        while !view.debugIsTextCached(for: items[0], settings: settings), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(view.debugIsTextCached(for: items[0], settings: settings), "表情下载完成后应回退游标补预热，而非被 prewarmHorizon 跳过")

        view.debugScheduleForTesting(at: 3.5)
        XCTAssertEqual(view.activeDanmakuCount, 1)
        XCTAssertEqual(view.telemetrySnapshot.syncRasterizationCount, 0)
    }
    func testPrewarmBatchCoalescingHoldsTinyFarAheadItemsUntilBatchOrLeadThreshold() async throws {
        DanmakuSharedTextGlyphCache.removeAll()
        defer { DanmakuSharedTextGlyphCache.removeAll() }
        let (view, window) = try makeAttachedView(width: 430, height: 242)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        let farItems = [
            DanmakuItem(id: "coal-1", time: 6.5, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "攒批预热弹幕一"),
            DanmakuItem(id: "coal-2", time: 6.8, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "攒批预热弹幕二"),
        ]
        let settings = DanmakuSettings()
        view.apply(configuration: Self.configuration(items: farItems, settings: settings))
        view.debugScheduleForTesting(at: 0.0)
        XCTAssertEqual(view.debugDispatchedPrewarmBatchCount, 0, "距上屏 >4.5s 且不足6条时应暂缓起后台任务")
        XCTAssertFalse(view.debugIsTextCached(for: farItems[0], settings: settings))

        view.debugScheduleForTesting(at: 2.5)
        XCTAssertEqual(view.debugDispatchedPrewarmBatchCount, 1, "进入 4.5s 提前量后应合并为单批后台预热")
        let deadline = ContinuousClock.now + .seconds(2)
        while !view.debugIsTextCached(for: farItems[1], settings: settings), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(view.debugIsTextCached(for: farItems[0], settings: settings))
        XCTAssertTrue(view.debugIsTextCached(for: farItems[1], settings: settings))
        let syncBefore = view.debugSynchronousTextRasterizationCount
        view.debugScheduleForTesting(at: 5.5)
        XCTAssertEqual(view.debugSynchronousTextRasterizationCount, syncBefore)
    }
    func testSharedGlyphCacheClearsOnDidEnterBackgroundNotification() async throws {
        DanmakuSharedTextGlyphCache.removeAll()
        defer { DanmakuSharedTextGlyphCache.removeAll() }
        let item = DanmakuItem(
            id: "bg-purge-1", time: 1.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "退后台清理共享缓存")
        let settings = DanmakuSettings()
        DanmakuSharedTextGlyphCache.prewarmPlainLiveItems([item], settings: settings)
        let (view, window) = try makeAttachedView(width: 430, height: 242)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        view.apply(configuration: Self.configuration(items: [item], settings: settings))
        let deadline = ContinuousClock.now + .seconds(2)
        while view.debugPlacedBulletCount == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        try await Task.sleep(for: .milliseconds(20))
        view.stop()

        let (freshView, freshWindow) = try makeAttachedView(width: 430, height: 242)
        defer {
            freshView.stop()
            freshWindow.isHidden = true
            freshWindow.rootViewController = nil
        }
        freshView.apply(configuration: Self.configuration(items: [item], settings: settings))
        freshView.debugScheduleForTesting(at: 0.5)
        XCTAssertEqual(freshView.debugSynchronousTextRasterizationCount, 1, "退后台通知应清空全局共享字形缓存")
    }
    func testPlayerMonotonicClockIgnoresSteadyStateJitterAndSyncsPauseRateDriftAndSeek() throws {
        XCTAssertFalse(DanmakuSyncBulletLayer().allowsEdgeAntialiasing, "柔边光晕弹幕层不应启用边缘硬抗锯齿")
        let (view, window) = try makeAttachedView(width: 844, height: 390)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        var snapshot = (mediaTime: 10.0, isAdvancing: true, rate: 1.0)
        view.debugPlayerClockSnapshotProvider = { snapshot }
        let items = [
            DanmakuItem(id: "mono-1", time: 10.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "单调时钟稳态测试"),
        ]
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: items, itemsRevision: 1, currentTime: 10.0, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
            settings: DanmakuSettings(hidesInPortrait: false), topInset: 0, bottomInset: 0))
        let clockLayer = try XCTUnwrap(view.debugPlayerClockLayer)
        XCTAssertTrue(view.isSyncLayerInstalled)
        XCTAssertEqual(clockLayer.speed, 1.0, accuracy: 0.001)
        XCTAssertEqual(view.activeDanmakuCount, 1)

        // 模拟稳态播放下 ±25ms / ±60ms 媒体时钟抖动：不得重锚定、不得重同步、速率保持 1.0
        let reanchorBaseline = view.debugPlayerClockReanchorCount
        let resyncBaseline = view.debugResyncCount
        let logicalAtStart = view.debugResolvedPlaybackTime
        snapshot.mediaTime = logicalAtStart + 0.025
        view.synchronizePlaybackTime(snapshot.mediaTime, force: false)
        snapshot.mediaTime = logicalAtStart - 0.060
        view.synchronizePlaybackTime(snapshot.mediaTime, force: false)
        XCTAssertEqual(view.debugPlayerClockReanchorCount, reanchorBaseline)
        XCTAssertEqual(view.debugResyncCount, resyncBaseline)
        XCTAssertEqual(view.debugPlayerClockEffectiveRate, 1.0, accuracy: 0.001)

        // 中等漂移（+0.26s）应通过 1.015x–1.04x 平滑追赶，而非硬跳变或清场重同步
        snapshot.mediaTime = view.debugResolvedPlaybackTime + 0.26
        view.synchronizePlaybackTime(snapshot.mediaTime, force: false)
        XCTAssertGreaterThan(view.debugPlayerClockEffectiveRate, 1.01)
        XCTAssertLessThanOrEqual(view.debugPlayerClockEffectiveRate, 1.041)
        XCTAssertEqual(view.debugResyncCount, resyncBaseline)

        // 暂停应立即冻结时钟图层 speed == 0
        snapshot.isAdvancing = false
        view.synchronizePlaybackTime(view.debugResolvedPlaybackTime, force: false)
        XCTAssertEqual(clockLayer.speed, 0, accuracy: 0.001)

        // 倍速切换（2.0x）应立即体现到时钟图层 speed == 2.0
        snapshot.isAdvancing = true
        snapshot.rate = 2.0
        view.synchronizePlaybackTime(view.debugResolvedPlaybackTime, force: false)
        XCTAssertEqual(clockLayer.speed, 2.0, accuracy: 0.001)

        // 大跨度 Seek（+4.0s）：触发全量重同步并立即重锚定
        snapshot.mediaTime = view.debugResolvedPlaybackTime + 4.0
        view.synchronizePlaybackTime(snapshot.mediaTime, force: false)
        XCTAssertEqual(view.debugResyncCount, resyncBaseline + 1)
    }
    func testScrollingAnimationAppliesStrict120HzInLandscapeAndRemapsWithoutKeepaliveSublayer() throws {
        let (view, window) = try makeAttachedView(width: 844, height: 390)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        var clockSnapshot = (mediaTime: 0.0, isAdvancing: true, rate: 1.0)
        view.debugDisplayMaximumFPSOverride = 120
        view.debugPlayerClockSnapshotProvider = { clockSnapshot }

        let scrollItem = DanmakuItem(id: "strict-120", time: 0.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "横屏单调高刷")
        let staticItem = DanmakuItem(id: "static-120", time: 0.3, mode: 5, fontSize: 25, color: 0xFFFFFF, text: "顶部统一高刷")
        // 默认弹幕设置应使用 60fps
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [scrollItem, staticItem], itemsRevision: 1, currentTime: 0.0, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
            settings: DanmakuSettings(hidesInPortrait: false), topInset: 0, bottomInset: 0))
        view.debugScheduleForTesting(at: 0.0)
        XCTAssertEqual(
            view.debugFirstScrollAnimationFrameRateRange,
            CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60))
        XCTAssertEqual(
            view.debugFirstStaticAnimationFrameRateRange,
            CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60))

        // 跟随屏幕模式在 120Hz 屏幕上锁定 120Hz
        let autoFollowSettings = DanmakuSettings(
            hidesInPortrait: false, danmakuKit: DanmakuKitRenderSettings(preferredFrameRate: .auto))
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [scrollItem, staticItem], itemsRevision: 1, currentTime: 0.0, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
            settings: autoFollowSettings, topInset: 0, bottomInset: 0))
        view.debugScheduleForTesting(at: 0.0)
        XCTAssertEqual(view.layer.sublayers?.count, 1, "只应挂载单调时钟图层，不得附加主线程保活或 CADisplayLink 图层")
        XCTAssertNotNil(view.debugPlayerClockLayer)
        XCTAssertEqual(
            view.debugFirstScrollAnimationFrameRateRange,
            CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120))
        XCTAssertEqual(
            view.debugFirstStaticAnimationFrameRateRange,
            CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120))

        // 切至紧凑竖屏内联小窗（<=500x360）仍保持 120Hz
        view.frame = CGRect(x: 0, y: 0, width: 390, height: 220)
        view.layoutIfNeeded()
        XCTAssertEqual(
            view.debugFirstScrollAnimationFrameRateRange,
            CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120))

        // 切回横屏并开启 2.0x 倍速（即便旧调用方传入 isLoadShedding=true）仍保持 120Hz
        view.frame = CGRect(x: 0, y: 0, width: 844, height: 390)
        view.layoutIfNeeded()
        clockSnapshot = (mediaTime: 0.5, isAdvancing: true, rate: 2.0)
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [scrollItem, staticItem], itemsRevision: 1, currentTime: 0.5, isPlaying: true, playbackRate: 2.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: true,
            settings: autoFollowSettings, topInset: 0, bottomInset: 0))
        XCTAssertEqual(
            view.debugFirstScrollAnimationFrameRateRange,
            CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120))

        // 用户手动切换帧率档位（60fps / 90fps）：在屏滚动与静止弹幕立即统一刷新
        clockSnapshot = (mediaTime: 0.6, isAdvancing: true, rate: 1.0)
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [scrollItem, staticItem], itemsRevision: 1, currentTime: 0.6, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
            settings: DanmakuSettings(
                hidesInPortrait: false,
                danmakuKit: DanmakuKitRenderSettings(preferredFrameRate: .fps60)),
            topInset: 0, bottomInset: 0))
        XCTAssertEqual(
            view.debugFirstScrollAnimationFrameRateRange,
            CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60))
        XCTAssertEqual(
            view.debugFirstStaticAnimationFrameRateRange,
            CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60))

        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [scrollItem, staticItem], itemsRevision: 1, currentTime: 0.7, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
            settings: DanmakuSettings(
                hidesInPortrait: false,
                danmakuKit: DanmakuKitRenderSettings(preferredFrameRate: .fps90)),
            topInset: 0, bottomInset: 0))
        XCTAssertEqual(
            view.debugFirstScrollAnimationFrameRateRange,
            CAFrameRateRange(minimum: 90, maximum: 90, preferred: 90))
        XCTAssertEqual(
            view.debugFirstStaticAnimationFrameRateRange,
            CAFrameRateRange(minimum: 90, maximum: 90, preferred: 90))

        // 1.0x 真实降载模式（Seek/缓冲）：在屏与新入场弹幕降为 30Hz；退出降载后恢复用户所选 90Hz
        clockSnapshot = (mediaTime: 15.0, isAdvancing: true, rate: 1.0)
        view.debugScheduleForTesting(at: 15.0)
        let loadShedItem = DanmakuItem(id: "shed-30", time: 15.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "降载弹幕")
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [scrollItem, staticItem, loadShedItem], itemsRevision: 2, currentTime: 15.0, isPlaying: true,
            playbackRate: 1.0, isEnabled: true, hasPresentedPlayback: true, isLoadShedding: true,
            settings: DanmakuSettings(
                hidesInPortrait: false,
                danmakuKit: DanmakuKitRenderSettings(preferredFrameRate: .fps90)),
            topInset: 0, bottomInset: 0))
        view.debugScheduleForTesting(at: 15.0)
        XCTAssertEqual(
            view.debugFirstScrollAnimationFrameRateRange,
            CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30))

        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [scrollItem, staticItem, loadShedItem], itemsRevision: 2, currentTime: 15.0, isPlaying: true,
            playbackRate: 1.0, isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
            settings: DanmakuSettings(
                hidesInPortrait: false,
                danmakuKit: DanmakuKitRenderSettings(preferredFrameRate: .fps90)),
            topInset: 0, bottomInset: 0))
        XCTAssertEqual(
            view.debugFirstScrollAnimationFrameRateRange,
            CAFrameRateRange(minimum: 90, maximum: 90, preferred: 90))
    }
    func testNativeUIKitDanmakuControllerBindsDirectlyWithoutSwiftUIHosting() {
        let controller = VideoDetailNativeDanmakuController()
        defer { controller.stop() }
        XCTAssertFalse(controller.containerView.isUserInteractionEnabled)
        XCTAssertTrue(controller.containerView.rendererHostView.superview === controller.containerView)

        controller.containerView.frame = CGRect(x: 0, y: 0, width: 844, height: 390)
        controller.containerView.layoutIfNeeded()
        XCTAssertEqual(controller.containerView.rendererHostView.frame, controller.containerView.bounds)

        controller.updateLayoutContext(
            usesLandscapePlaybackChrome: true, isPortraitFullscreen: false, isFullscreenActive: true,
            logicalCanvasSize: nil, videoAspectRatio: 16.0 / 9.0, isLayoutTransitioning: false,
            isAudioOnlyPlayback: true)
        XCTAssertTrue(controller.containerView.isHidden)

        controller.updateLayoutContext(
            usesLandscapePlaybackChrome: true, isPortraitFullscreen: false, isFullscreenActive: true,
            logicalCanvasSize: nil, videoAspectRatio: 16.0 / 9.0, isLayoutTransitioning: false,
            isAudioOnlyPlayback: false)
        XCTAssertFalse(controller.containerView.isHidden)
    }
    func testNativeDanmakuOverlayStateAndControllerHandlePublishedWillSetWithoutStaleLoadSheddingOrWindowLag() {
        let store = VideoDetailDanmakuRenderStore()
        let items = (0..<160).map { idx in
            DanmakuItem(
                id: "willset-\(idx)", time: Double(idx) * 0.5, mode: 1, fontSize: 25,
                color: 0xFFFFFF, text: "滑窗与降载同步_\(idx)")
        }
        var snapshot = VideoDetailDanmakuRenderSnapshot()
        snapshot.items = items
        snapshot.itemsRevision = 1
        snapshot.isDanmakuEnabled = true
        snapshot.effectiveSettings = DanmakuSettings(hidesInPortrait: false)
        store.update(snapshot)

        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "willSet regression", referer: "https://www.bilibili.com",
            engine: AVPlayerHLSBridgeEngine())
        player.isBuffering = true

        let controller = VideoDetailNativeDanmakuController()
        defer { controller.stop() }
        controller.bind(store: store, playerViewModel: player) { _, _ in }
        controller.updateLayoutContext(
            usesLandscapePlaybackChrome: true, isPortraitFullscreen: false, isFullscreenActive: true,
            logicalCanvasSize: CGSize(width: 844, height: 390), videoAspectRatio: 16.0 / 9.0,
            isLayoutTransitioning: false, isAudioOnlyPlayback: false)

        XCTAssertTrue(controller.debugOverlaySnapshot.isLoadShedding)
        XCTAssertEqual(controller.debugAppliedLoadShedding, true)

        // 1. 缓冲结束时 isBuffering true -> false：不得因 Combine @Published willSet 读取旧值而卡在 30Hz 降载
        player.isBuffering = false
        XCTAssertFalse(controller.debugOverlaySnapshot.isLoadShedding, "overlayState 不应被 willSet 锁死在降载态")
        XCTAssertEqual(controller.debugAppliedLoadShedding, false, "nativeController 必须在同一次发射立即解除降载")

        // 2. 跨过 16 秒窗口桶（0 -> 15.8 -> 16.2）：窗口切片与 controller 应用 revision 必须同拍推进，无 16s/32s 滞后
        let initialRevision = controller.debugAppliedItemsRevision
        player.playbackClock.update(time: 15.8, duration: 120, force: true)
        XCTAssertEqual(controller.debugAppliedItemsRevision, initialRevision)
        player.playbackClock.update(time: 16.2, duration: 120, force: true)
        XCTAssertNotEqual(controller.debugOverlaySnapshot.itemsRevision, initialRevision)
        XCTAssertEqual(
            controller.debugAppliedItemsRevision, controller.debugOverlaySnapshot.itemsRevision,
            "nativeController 必须在跨过 16s 桶的同一次发射立即应用新窗口")
    }
    func testNativeDanmakuControllerResetForContentSwitchClearsActiveItemsAndRebindsCleanly() {
        let store = VideoDetailDanmakuRenderStore()
        var snapshotA = VideoDetailDanmakuRenderSnapshot()
        snapshotA.items = [
            DanmakuItem(id: "videoA-1", time: 1.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "旧视频弹幕"),
        ]
        snapshotA.itemsRevision = 1
        snapshotA.isDanmakuEnabled = true
        snapshotA.effectiveSettings = DanmakuSettings(hidesInPortrait: false)
        store.update(snapshotA)

        let playerA = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Video A", referer: "https://www.bilibili.com/video/BV1A",
            metricsID: "BV1A", engine: AVPlayerHLSBridgeEngine())
        let controller = VideoDetailNativeDanmakuController()
        defer { controller.stop() }

        controller.bind(store: store, playerViewModel: playerA) { _, _ in }
        controller.updateLayoutContext(
            usesLandscapePlaybackChrome: true, isPortraitFullscreen: false, isFullscreenActive: true,
            logicalCanvasSize: CGSize(width: 430, height: 932), videoAspectRatio: 16.0 / 9.0,
            isLayoutTransitioning: false, isAudioOnlyPlayback: false)
        XCTAssertEqual(controller.debugOverlaySnapshot.items.map(\.id), ["videoA-1"])
        XCTAssertNotNil(controller.debugAppliedItemsRevision)

        // Switching videos in place must immediately wipe Video A's items and reset applied state.
        controller.resetForContentSwitch()
        XCTAssertTrue(controller.debugOverlaySnapshot.items.isEmpty)
        XCTAssertFalse(controller.debugOverlaySnapshot.hasPresentedPlayback)
        XCTAssertNil(controller.debugAppliedItemsRevision)

        // Binding Video B must cleanly reactivate the same controller with only Video B's danmaku.
        var snapshotB = VideoDetailDanmakuRenderSnapshot()
        snapshotB.items = [
            DanmakuItem(id: "videoB-1", time: 0.5, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "新视频弹幕"),
        ]
        snapshotB.itemsRevision = 2
        snapshotB.isDanmakuEnabled = true
        snapshotB.effectiveSettings = DanmakuSettings(hidesInPortrait: false)
        store.update(snapshotB)

        let playerB = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Video B", referer: "https://www.bilibili.com/video/BV1B",
            metricsID: "BV1B", engine: AVPlayerHLSBridgeEngine())
        controller.bind(store: store, playerViewModel: playerB) { _, _ in }
        XCTAssertEqual(controller.debugOverlaySnapshot.items.map(\.id), ["videoB-1"])
        XCTAssertEqual(controller.debugAppliedItemsRevision, controller.debugOverlaySnapshot.itemsRevision)

        // Terminating the bound player must unbind rather than freezing stale danmaku on screen.
        playerB.stop(reason: .replacedByAnotherPlayer)
        var emptySnapshot = VideoDetailDanmakuRenderSnapshot()
        emptySnapshot.items = []
        emptySnapshot.itemsRevision = 3
        emptySnapshot.isDanmakuEnabled = true
        emptySnapshot.effectiveSettings = DanmakuSettings(hidesInPortrait: false)
        store.update(emptySnapshot)
        XCTAssertTrue(controller.debugOverlaySnapshot.items.isEmpty)
        XCTAssertFalse(controller.debugOverlaySnapshot.hasPresentedPlayback)
    }
    func testDenseBurstPrewarmPreservesImminentCacheHitsAndCapsUrgentSyncRasterizationPerTick() async throws {
        DanmakuSharedTextGlyphCache.removeAll()
        defer { DanmakuSharedTextGlyphCache.removeAll() }

        let (view, window) = try makeAttachedView(width: 956, height: 440)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        let settings = DanmakuSettings(
            hidesInPortrait: false,
            danmakuKit: DanmakuKitRenderSettings(displayArea: .full, allowsDanmakuOverlap: true))

        // Part A: 260 unique long danmaku across t=2.0...9.8s -> density cap keeps imminent bullets hot instead of thrashing
        let denseItems = (0..<260).map { idx in
            DanmakuItem(
                id: "dense-\(idx)",
                time: 2.0 + Double(idx) * 0.03,
                mode: 1,
                fontSize: 25,
                color: 0xFFFFFF,
                text: "高密长弹幕密度保护验证测试条目_\(idx)_横向占位宽度拉长")
        }
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: denseItems, itemsRevision: 1, currentTime: 0.0, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false, settings: settings,
            topInset: 0, bottomInset: 0))
        view.debugPlayerClockSnapshotProvider = { (mediaTime: 0.0, isAdvancing: true, rate: 1.0) }
        view.debugScheduleForTesting(at: 0.0)
        view.debugScheduleForTesting(at: 0.5)
        view.debugScheduleForTesting(at: 1.0)
        view.debugScheduleForTesting(at: 1.5)

        let deadline = ContinuousClock.now + .seconds(2)
        while !view.debugIsTextCached(for: denseItems[0], settings: settings), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(120))

        for idx in 0..<25 {
            XCTAssertTrue(
                view.debugIsTextCached(for: denseItems[idx], settings: settings),
                "近场即将上屏的高密弹幕 #\(idx) 不应被远端预热挤出缓存")
        }
        XCTAssertLessThan(
            view.debugBackgroundPrewarmRasterizationCount, 160,
            "高密场景后台预热应受密度预算约束，不得无界预热全部 260 条")

        // Part B: 30 uncached urgent items (<= currentTime + 0.45) on a fresh view -> single tick caps urgent sync rasterizations <= 2
        let (urgentView, urgentWindow) = try makeAttachedView(width: 956, height: 440)
        defer {
            urgentView.stop()
            urgentWindow.isHidden = true
            urgentWindow.rootViewController = nil
        }
        let urgentBurst = (0..<30).map { idx in
            DanmakuItem(
                id: "urgent-cap-\(idx)",
                time: 0.05 + Double(idx) * 0.008,
                mode: 1,
                fontSize: 25,
                color: 0xFFFFFF,
                text: "紧急同步光栅化上限验证_\(idx)")
        }
        urgentView.apply(configuration: DanmakuOverlayConfiguration(
            items: urgentBurst, itemsRevision: 1, currentTime: 0.35, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false, settings: settings,
            topInset: 0, bottomInset: 0))
        urgentView.debugPlayerClockSnapshotProvider = { (mediaTime: 0.35, isAdvancing: true, rate: 1.0) }

        let syncBeforeTick = urgentView.debugSynchronousTextRasterizationCount
        urgentView.debugTickSchedulerForTesting(at: 0.35)
        let singleTickSyncDelta = urgentView.debugSynchronousTextRasterizationCount - syncBeforeTick
        XCTAssertLessThanOrEqual(singleTickSyncDelta, 2, "单次调度拍内主线程同步光栅化不得超过 2 次")

        let drainDeadline = ContinuousClock.now + .seconds(2)
        while urgentView.activeDanmakuCount < 30, ContinuousClock.now < drainDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(urgentView.activeDanmakuCount, 30, "分帧后台回填后所有紧急弹幕应正常上屏")
        let totalSyncDelta = urgentView.debugSynchronousTextRasterizationCount - syncBeforeTick
        XCTAssertLessThanOrEqual(totalSyncDelta, 8, "后台紧急回填接管后总同步光栅化应远低于 30")
    }
    func testPortraitHighBusyBacklogStillPrewarmsImminentFutureLanesAndPreservesHorizonOnWindowSlide() async throws {
        DanmakuSharedTextGlyphCache.removeAll()
        defer { DanmakuSharedTextGlyphCache.removeAll() }

        let (view, window) = try makeAttachedView(width: 430, height: 242)
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        let settings = DanmakuSettings(
            hidesInPortrait: false,
            danmakuKit: DanmakuKitRenderSettings(
                displayArea: .topHalf, allowsDanmakuOverlap: false, mergesDuplicateDanmaku: true))

        // 120 overdue/busy backlog items in t=0.0...1.8s + 40 future-lane items in t=2.0...4.5s
        let backlog = (0..<120).map { idx in
            DanmakuItem(
                id: "backlog-\(idx)", time: Double(idx) * 0.015, mode: 1, fontSize: 25,
                color: 0xFFFFFF, text: "竖屏积压弹幕条目_\(idx)")
        }
        let futureLanes = (0..<40).map { idx in
            DanmakuItem(
                id: "future-\(idx)", time: 2.0 + Double(idx) * 0.06, mode: 1, fontSize: 25,
                color: 0xFFFFFF, text: "竖屏未来轨道弹幕_\(idx)")
        }
        let initialItems = backlog + futureLanes
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: initialItems, itemsRevision: 1, currentTime: 1.8, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false, settings: settings,
            topInset: 0, bottomInset: 0, itemsAreSortedUnique: true))
        view.debugPlayerClockSnapshotProvider = { (mediaTime: 1.8, isAdvancing: true, rate: 1.0) }
        view.debugTickSchedulerForTesting(at: 1.8)

        let deadline = ContinuousClock.now + .seconds(2)
        while !view.debugIsTextCached(for: futureLanes[14], settings: settings), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        try await Task.sleep(for: .milliseconds(120))
        for idx in 0..<15 {
            XCTAssertTrue(
                view.debugIsTextCached(for: futureLanes[idx], settings: settings),
                "竖屏积压 120 条时，未来轨道弹幕 #\(idx) 仍应完成预热")
        }

        // Simulate 16s sliding window shift appending tail far beyond prewarm horizon (t=32s)
        let dispatchedBatchesBeforeSlide = view.debugDispatchedPrewarmBatchCount
        let tail = (0..<20).map { idx in
            DanmakuItem(
                id: "slide-tail-\(idx)", time: 32.0 + Double(idx) * 0.1, mode: 1, fontSize: 25,
                color: 0xFFFFFF, text: "远端滑窗尾段_\(idx)")
        }
        let slidWindow = Array(initialItems.dropFirst(10)) + tail
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: slidWindow, itemsRevision: 2, currentTime: 1.8, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false, settings: settings,
            topInset: 0, bottomInset: 0, itemsAreSortedUnique: true))
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(
            view.debugDispatchedPrewarmBatchCount, dispatchedBatchesBeforeSlide,
            "16 秒滑窗仅追加远端尾段时不应重置预热游标导致重复派发预热")
    }
    func testDuoInPlaceAndFullscreenStageLoanClearLogicalCanvasSizeAndResizeRendererToFullscreenBounds() throws {
        let splitSize = CGSize(width: 570, height: 320)
        let duoFullscreenSize = CGSize(width: 951, height: 669)

        let inlineResolved = VideoDetailNativeDanmakuLayoutPolicy.resolve(
            VideoDetailNativeDanmakuLayoutContextInput(
                prewarmLandscape: nil, isLandscape: false, layoutLandscape: false, isPortraitFullscreen: false,
                isInPlaceFullscreen: false, isFullscreenStageLoaned: false, isNativeFullScreenPresented: false,
                storedLogicalCanvasSize: splitSize))
        XCTAssertFalse(inlineResolved.isFullscreenActive)
        XCTAssertFalse(inlineResolved.usesLandscapePlaybackChrome)
        XCTAssertEqual(inlineResolved.logicalCanvasSize, splitSize)

        let inPlaceStageResolved = VideoDetailNativeDanmakuLayoutPolicy.resolve(
            VideoDetailNativeDanmakuLayoutContextInput(
                prewarmLandscape: nil, isLandscape: false, layoutLandscape: false, isPortraitFullscreen: false,
                isInPlaceFullscreen: true, isFullscreenStageLoaned: true, isNativeFullScreenPresented: false,
                storedLogicalCanvasSize: splitSize))
        XCTAssertTrue(inPlaceStageResolved.isFullscreenActive)
        XCTAssertTrue(inPlaceStageResolved.usesLandscapePlaybackChrome)
        XCTAssertNil(
            inPlaceStageResolved.logicalCanvasSize,
            "Duo in-place fullscreen must clear inline logicalCanvasSize so danmaku expands to fullscreen bounds")

        let stageLoanOnlyResolved = VideoDetailNativeDanmakuLayoutPolicy.resolve(
            VideoDetailNativeDanmakuLayoutContextInput(
                prewarmLandscape: nil, isLandscape: false, layoutLandscape: false, isPortraitFullscreen: false,
                isInPlaceFullscreen: false, isFullscreenStageLoaned: true, isNativeFullScreenPresented: false,
                storedLogicalCanvasSize: splitSize))
        XCTAssertTrue(stageLoanOnlyResolved.isFullscreenActive)
        XCTAssertTrue(stageLoanOnlyResolved.usesLandscapePlaybackChrome)
        XCTAssertNil(stageLoanOnlyResolved.logicalCanvasSize)

        // End-to-end check on VideoDetailNativeDanmakuController + DanmakuRendererHostView frame resizing.
        let controller = VideoDetailNativeDanmakuController()
        let hostContainer = controller.containerView
        hostContainer.frame = CGRect(origin: .zero, size: splitSize)
        hostContainer.layoutIfNeeded()
        controller.updateLayoutContext(
            usesLandscapePlaybackChrome: inlineResolved.usesLandscapePlaybackChrome,
            isPortraitFullscreen: false,
            isFullscreenActive: inlineResolved.isFullscreenActive,
            logicalCanvasSize: inlineResolved.logicalCanvasSize,
            videoAspectRatio: 16.0 / 9.0,
            isLayoutTransitioning: false,
            isAudioOnlyPlayback: false)
        let rendererView = try XCTUnwrap(hostContainer.rendererHostView.subviews.first)
        XCTAssertEqual(rendererView.frame, CGRect(origin: .zero, size: splitSize))

        // Enter Duo 951x669 fullscreen stage while inline storedLogicalCanvasSize is still 570x320.
        controller.updateLayoutContext(
            usesLandscapePlaybackChrome: inPlaceStageResolved.usesLandscapePlaybackChrome,
            isPortraitFullscreen: false,
            isFullscreenActive: inPlaceStageResolved.isFullscreenActive,
            logicalCanvasSize: inPlaceStageResolved.logicalCanvasSize,
            videoAspectRatio: 16.0 / 9.0,
            isLayoutTransitioning: false,
            isAudioOnlyPlayback: false)
        hostContainer.frame = CGRect(origin: .zero, size: duoFullscreenSize)
        hostContainer.layoutIfNeeded()
        XCTAssertEqual(
            rendererView.frame, CGRect(origin: .zero, size: duoFullscreenSize),
            "Danmaku renderer must expand to full 951x669 fullscreen canvas instead of staying at 570x320")

        // Exit fullscreen back to split 570x320.
        hostContainer.frame = CGRect(origin: .zero, size: splitSize)
        hostContainer.layoutIfNeeded()
        controller.updateLayoutContext(
            usesLandscapePlaybackChrome: inlineResolved.usesLandscapePlaybackChrome,
            isPortraitFullscreen: false,
            isFullscreenActive: inlineResolved.isFullscreenActive,
            logicalCanvasSize: inlineResolved.logicalCanvasSize,
            videoAspectRatio: 16.0 / 9.0,
            isLayoutTransitioning: false,
            isAudioOnlyPlayback: false)
        XCTAssertEqual(rendererView.frame, CGRect(origin: .zero, size: splitSize))
    }

    func testPortraitFeedLandscapeDanmakuHonorsDisplayAreaPresetsAcrossFullVisibleCanvas() throws {
        let viewport = CGSize(width: 440, height: 956)
        let band = try XCTUnwrap(
            PortraitFeedChromePolicy.danmakuBand(
                containerSize: viewport, aspectRatio: 16.0 / 9.0, topSafeInset: 59, bottomSafeInset: 34))
        let pictureFrame = PortraitFeedChromePolicy.coverFrame(in: viewport, aspectRatio: 16.0 / 9.0)
        let items = (0..<24).map { idx in
            DanmakuItem(
                id: "pf-area-\(idx)", time: 0.05 + Double(idx) * 0.01, mode: 1, fontSize: 25, color: 0xFFFFFF,
                text: "测试弹幕行\(idx)这是一条较长的弹幕内容")
        }

        func maxBulletMetrics(for area: DanmakuDisplayArea) throws -> (maxY: CGFloat, laneCount: Int) {
            let (view, window) = try makeAttachedView(width: viewport.width, height: viewport.height)
            defer {
                view.stop()
                window.isHidden = true
                window.rootViewController = nil
            }
            let settings = DanmakuSettings(
                danmakuKit: DanmakuKitRenderSettings(displayArea: area, allowsDanmakuOverlap: false))
            view.apply(configuration: DanmakuOverlayConfiguration(
                items: items, itemsRevision: 1, currentTime: 0, isPlaying: false, playbackRate: 1, isEnabled: true,
                hasPresentedPlayback: true, isLoadShedding: false, settings: settings, topInset: 0, bottomInset: 0,
                videoAspectRatio: 16.0 / 9.0, itemsAreSortedUnique: true,
                contentFrameOverride: band, pictureFrameOverride: pictureFrame))
            view.debugScheduleForTesting(at: 0.5)
            let frames = items.compactMap { view.debugActiveBulletFrame(for: $0.id) }
            XCTAssertFalse(frames.isEmpty, "Expected scheduled danmaku bullets for area \(area.title)")
            return (maxY: frames.map(\.maxY).max() ?? 0, laneCount: view.debugScrollLaneCount)
        }

        let quarter = try maxBulletMetrics(for: .topQuarter)
        let half = try maxBulletMetrics(for: .topHalf)
        let full = try maxBulletMetrics(for: .full)

        XCTAssertLessThan(quarter.laneCount, half.laneCount)
        XCTAssertLessThan(half.laneCount, full.laneCount)
        XCTAssertLessThanOrEqual(
            quarter.maxY, pictureFrame.minY + 24,
            "1/4 area should remain concentrated near the top letterbox band above the 16:9 video")
        XCTAssertGreaterThan(half.maxY, quarter.maxY + 80, "1/2 area must expand well past 1/4")
        XCTAssertGreaterThan(
            full.maxY, pictureFrame.maxY + 40,
            "Full area must span across and below the 16:9 video instead of being trapped in top 4 lanes")
        XCTAssertLessThanOrEqual(
            full.maxY, band.maxY + 2,
            "Full area must stop cleanly above the bottom uploader/progress/toolbar controls")
    }
    private static func rgbaBytes(for image: CGImage) throws -> [UInt8] {
        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let context = try XCTUnwrap(CGContext(
            data: &buffer, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: colorSpace, bitmapInfo: bitmapInfo))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }
}
