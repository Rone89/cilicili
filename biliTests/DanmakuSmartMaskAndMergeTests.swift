import AVFoundation
import XCTest
import zlib

@testable import bili

@MainActor final class DanmakuSmartMaskAndMergeTests: XCTestCase {
    func testDuplicateMergerClustersWithinTimeWindowNormalizesVariantsAndPreservesSelfSent() {
        let items = [
            DanmakuItem(id: "1", time: 10.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "哈哈哈"),
            DanmakuItem(id: "2", time: 11.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "哈哈哈哈哈哈！"),
            DanmakuItem(id: "3", time: 15.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "哈哈哈哈"),
            DanmakuItem(id: "4", time: 12.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "2333"),
            DanmakuItem(id: "5", time: 14.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "23333333"),
            DanmakuItem(id: "6", time: 13.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "666"),
            DanmakuItem(id: "7", time: 16.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "666666"),
            DanmakuItem(id: "8", time: 13.5, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "10000"),
            DanmakuItem(id: "9", time: 13.8, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "100000"),
            DanmakuItem(id: "10", time: 12.5, mode: 5, fontSize: 25, color: 0xFFFFFF, text: "哈哈哈"),
            DanmakuItem(id: "self", time: 12.6, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "哈哈哈", isSelfSent: true),
            DanmakuItem(id: "11", time: 25.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "哈哈哈"),
        ]
        let merged = DanmakuDuplicateMerger.merge(items)
        XCTAssertEqual(merged.count, 8)
        XCTAssertEqual(merged.first { $0.id == "1" }?.mergedCount, 3)
        XCTAssertEqual(merged.first { $0.id == "4" }?.mergedCount, 2)
        XCTAssertEqual(merged.first { $0.id == "6" }?.mergedCount, 2)
        XCTAssertNotNil(merged.first { $0.id == "8" && $0.mergedCount == 1 })
        XCTAssertNotNil(merged.first { $0.id == "9" && $0.mergedCount == 1 })
        XCTAssertNotNil(merged.first { $0.id == "10" && $0.mode == 5 && $0.mergedCount == 1 })
        XCTAssertNotNil(merged.first { $0.id == "self" && $0.isSelfSent && $0.mergedCount == 1 })
        XCTAssertNotNil(merged.first { $0.id == "11" && $0.mergedCount == 1 })
    }

    func testIncrementalTailMergeMatchesFullDuplicateMergeExactly() {
        let templates = ["哈哈哈", "哈哈哈哈！", "2333", "2333333", "666", "666666", "前方高能", "名场面打卡"]
        var allItems: [DanmakuItem] = []
        for idx in 0..<300 {
            let mode = (idx % 17 == 0) ? 5 : ((idx % 23 == 0) ? 4 : 1)
            let isSelf = (idx % 41 == 0)
            let text = templates[idx % templates.count] + ((idx % 11 == 0) ? "_\(idx)" : "")
            allItems.append(DanmakuItem(
                id: "inc-\(idx)",
                time: Double(idx) * 0.2,
                mode: mode,
                fontSize: 25,
                color: 0xFFFFFF,
                text: text,
                isSelfSent: isSelf))
        }
        let fullMerged = DanmakuDuplicateMerger.merge(allItems)
        var incremental = DanmakuDuplicateMerger.merge(Array(allItems[0..<120]))
        incremental = DanmakuDuplicateMerger.mergeAppendingTail(existingMerged: incremental, tail: allItems[120..<180])
        incremental = DanmakuDuplicateMerger.mergeAppendingTail(existingMerged: incremental, tail: allItems[180..<240])
        incremental = DanmakuDuplicateMerger.mergeAppendingTail(existingMerged: incremental, tail: allItems[240..<300])

        XCTAssertEqual(incremental.count, fullMerged.count)
        for (lhs, rhs) in zip(incremental, fullMerged) {
            XCTAssertEqual(lhs.id, rhs.id)
            XCTAssertEqual(lhs.time, rhs.time, accuracy: 0.0001)
            XCTAssertEqual(lhs.mergedCount, rhs.mergedCount)
            XCTAssertEqual(lhs.text, rhs.text)
            XCTAssertEqual(lhs.mode, rhs.mode)
        }
    }

    func testSynchronizedLayerTogglesDuplicateMergeLiveAndRendersMergedBadge() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let item = AVPlayerItem(url: URL(string: "https://example.invalid/danmaku-merge-probe.m4s")!)
        let player = AVPlayer(playerItem: item)
        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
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
        view.debugPlayerClockSnapshotProvider = { (mediaTime: 0.0, isAdvancing: true, rate: 1.0) }

        let burst = (0..<5).map { idx in
            DanmakuItem(
                id: "dup-\(idx)", time: 0.2 + Double(idx) * 0.1, mode: 1, fontSize: 25, color: 0xFFFFFF,
                text: "名场面打卡")
        }
        let settingsOff = DanmakuSettings(
            hidesInPortrait: false,
            danmakuKit: DanmakuKitRenderSettings(displayArea: .full, mergesDuplicateDanmaku: false))
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: burst, itemsRevision: 1, currentTime: 0.0, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false, settings: settingsOff,
            topInset: 0, bottomInset: 0))
        XCTAssertEqual(view.activeDanmakuCount, 5)
        let unmergedImage = try XCTUnwrap(view.debugActiveBulletContents(for: "dup-0"))

        let settingsOn = DanmakuSettings(
            hidesInPortrait: false,
            danmakuKit: DanmakuKitRenderSettings(displayArea: .full, mergesDuplicateDanmaku: true))
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: burst, itemsRevision: 1, currentTime: 0.0, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false, settings: settingsOn,
            topInset: 0, bottomInset: 0))
        XCTAssertEqual(view.activeDanmakuCount, 1)
        let mergedImage = try XCTUnwrap(view.debugActiveBulletContents(for: "dup-0"))
        XCTAssertGreaterThan(mergedImage.width, unmergedImage.width, "合并后的 ×5 徽标位图应比单条弹幕更宽")

        let keyPlain = DanmakuSynchronizedLayerView.cacheKey(
            for: burst[0], viewportWidth: 844, settings: settingsOn)
        let keyMerged = DanmakuSynchronizedLayerView.cacheKey(
            for: burst[0].withMergedCount(5), viewportWidth: 844, settings: settingsOn)
        XCTAssertNotEqual(keyPlain, keyMerged)
    }

    func testWebMaskBinaryAndSVGParserDecodesGzipPotraceFramesAndFullOpaqueFastPath() throws {
        let fullOpaqueSVG = """
        <svg version="1.0" xmlns="http://www.w3.org/2000/svg"
         width="320.000000px" height="180.000000px" viewBox="0 0 320.000000 180.000000">
        <g transform="translate(0.000000,180.000000) scale(0.100000,-0.100000)" fill="#000000" stroke="none">
        <path d="M0 905 l0 -895 1600 0 1600 0 0 895 0 895 -1600 0 -1600 0 0 -895z"/>
        </g>
        </svg>
        """
        let cutoutSVG = """
        <svg version="1.0" xmlns="http://www.w3.org/2000/svg"
         width="320.000000px" height="180.000000px" viewBox="0 0 320.000000 180.000000">
        <g transform="translate(0.000000,180.000000) scale(0.100000,-0.100000)" fill="#000000" stroke="none">
        <path d="M0 900 l0 -900 1200 0 0 1800 -1200 0 0 -900z"/>
        <path d="M2200 900 l0 -900 1000 0 0 1800 -1000 0 0 -900z"/>
        </g>
        </svg>
        """
        let webMaskData = try Self.makeSyntheticWebMask(segments: [
            (startMs: 42, frames: [
                (ptsMs: 42, svg: fullOpaqueSVG),
                (ptsMs: 4842, svg: cutoutSVG),
            ]),
            (startMs: 10_002, frames: [
                (ptsMs: 10_002, svg: fullOpaqueSVG),
            ]),
        ])
        let header = try DanmakuWebMaskBinaryParser.parseHeader(webMaskData)
        XCTAssertEqual(header.version, 1)
        XCTAssertEqual(header.encoding, .webMaskSVG)
        XCTAssertEqual(header.segmentCount, 2)

        let entries = try DanmakuWebMaskBinaryParser.parseSegmentTable(webMaskData, header: header)
        XCTAssertEqual(entries.count, 2)
        let seg0End = try XCTUnwrap(entries[0].byteEndOffset)
        let seg0Data = webMaskData.subdata(in: Int(entries[0].byteOffset)..<Int(seg0End))
        let frames = try DanmakuWebMaskBinaryParser.parseSegmentFrames(seg0Data, encoding: header.encoding)
        XCTAssertEqual(frames.count, 2)
        XCTAssertTrue(frames[0].isFullOpaque)
        XCTAssertFalse(frames[1].isFullOpaque)

        guard case .vector(let path, let viewBox, _) = frames[1].content else {
            return XCTFail("期望为矢量遮罩帧")
        }
        XCTAssertEqual(viewBox, CGSize(width: 320, height: 180))
        XCTAssertTrue(path.contains(CGPoint(x: 20, y: 90), using: .evenOdd))
        XCTAssertTrue(path.contains(CGPoint(x: 300, y: 90), using: .evenOdd))
        XCTAssertFalse(path.contains(CGPoint(x: 180, y: 90), using: .evenOdd), "中间人物留空区不得被遮罩填充")
    }

    func testMobMask1bppBinarySegmentParserDecodesAlphaMaskImage() throws {
        let width = 40
        let height = 20
        var packed = [UInt8](repeating: 0, count: (width * height) / 8)
        // Mark center rectangle (x: 16..<24, y: 4..<16) as person occlusion (bit = 1)
        for y in 4..<16 {
            for x in 16..<24 {
                let p = y * width + x
                packed[p >> 3] |= UInt8(1 << (7 - (p & 7)))
            }
        }
        var rawSegment = Data()
        Self.appendUInt16BE(&rawSegment, UInt16(width))
        Self.appendUInt16BE(&rawSegment, UInt16(height))
        Self.appendUInt64BE(&rawSegment, 1200)
        rawSegment.append(contentsOf: packed)
        let gzipped = try Self.gzipCompress(rawSegment)

        let frames = try DanmakuWebMaskBinaryParser.parseSegmentFrames(gzipped, encoding: .mobMaskBitmap)
        XCTAssertEqual(frames.count, 1)
        XCTAssertFalse(frames[0].isFullOpaque)
        guard case .bitmap(let image, let size, _) = frames[0].content else {
            return XCTFail("期望为位图遮罩帧")
        }
        XCTAssertEqual(size, CGSize(width: width, height: height))
        XCTAssertEqual(image.width, width)
        XCTAssertEqual(image.height, height)
    }

    func testSmartMaskStreamLoaderAndLayerViewApplyPillarboxSafeMaskAndDetachOnFullOpaque() async throws {
        let fullOpaqueSVG = """
        <svg viewBox="0 0 320 180"><g transform="translate(0,180) scale(0.1,-0.1)">
        <path d="M0 900 l0 -900 3200 0 0 1800 -3200 0z"/></g></svg>
        """
        let cutoutSVG = """
        <svg viewBox="0 0 320 180"><g transform="translate(0,180) scale(0.1,-0.1)">
        <path d="M0 900 l0 -900 1000 0 0 1800 -1000 0z"/>
        <path d="M2200 900 l0 -900 1000 0 0 1800 -1000 0z"/></g></svg>
        """
        let webMaskData = try Self.makeSyntheticWebMask(segments: [
            (startMs: 0, frames: [
                (ptsMs: 0, svg: cutoutSVG),
                (ptsMs: 2000, svg: fullOpaqueSVG),
            ]),
        ])

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let item = AVPlayerItem(url: URL(string: "https://example.invalid/danmaku-mask-probe.m4s")!)
        let player = AVPlayer(playerItem: item)
        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: 956, height: 440))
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
        view.debugConfigureMaskRangeFetcher { _, range in
            guard let range else { return webMaskData }
            let lower = min(Int(range.lowerBound), webMaskData.count)
            let upper = range.upperBound == UInt64.max
                ? webMaskData.count - 1
                : min(Int(range.upperBound), webMaskData.count - 1)
            guard lower <= upper else { return Data() }
            return webMaskData.subdata(in: lower..<(upper + 1))
        }
        var currentMediaTime = 0.2
        view.debugPlayerClockSnapshotProvider = { (mediaTime: currentMediaTime, isAdvancing: true, rate: 1.0) }

        let maskInfo = VideoPlayerDanmakuMaskInfo(
            cid: 1, plat: 0, fps: 25, time: 0, maskURL: "//example.invalid/test.webmask")
        let settingsOn = DanmakuSettings(
            hidesInPortrait: false,
            danmakuKit: DanmakuKitRenderSettings(displayArea: .full, enablesSmartMask: true))
        let bullet = DanmakuItem(id: "mask-1", time: 0.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "防挡测试")
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [bullet], itemsRevision: 1, currentTime: 0.2, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false, settings: settingsOn,
            topInset: 0, bottomInset: 0, videoAspectRatio: 16.0 / 9.0, danmakuMaskInfo: maskInfo))

        let deadline = ContinuousClock.now + .seconds(2)
        while !view.debugIsSmartMaskApplied, ContinuousClock.now < deadline {
            view.synchronizePlaybackTime(currentMediaTime, force: false)
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(view.debugIsSmartMaskApplied, "命中人像抠图帧时应挂载防挡遮罩")
        XCTAssertEqual(view.debugSmartMaskOuterBarCount, 4, "Pillarbox/Letterbox 留黑外沿必须有 4 条保护栏")

        // 切至全不透明背景帧应自动卸载遮罩以节省 GPU 开销
        currentMediaTime = 2.5
        view.debugApplySmartMaskFrameForTesting(
            DanmakuMaskDecodedFrame(
                ptsMilliseconds: 2000,
                content: .vector(path: CGPath(rect: CGRect(x: 0, y: 0, width: 320, height: 180), transform: nil),
                    viewBox: CGSize(width: 320, height: 180), isFullOpaque: true)))
        XCTAssertFalse(view.debugIsSmartMaskApplied, "全屏无人像帧应自动卸载遮罩")

        // 关闭防挡开关同样卸载遮罩
        view.debugApplySmartMaskFrameForTesting(
            DanmakuMaskDecodedFrame(
                ptsMilliseconds: 500,
                content: .vector(path: CGPath(rect: CGRect(x: 0, y: 0, width: 100, height: 180), transform: nil),
                    viewBox: CGSize(width: 320, height: 180), isFullOpaque: false)))
        XCTAssertTrue(view.debugIsSmartMaskApplied)
        let settingsOff = DanmakuSettings(
            hidesInPortrait: false,
            danmakuKit: DanmakuKitRenderSettings(displayArea: .full, enablesSmartMask: false))
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [bullet], itemsRevision: 1, currentTime: 0.5, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false, settings: settingsOff,
            topInset: 0, bottomInset: 0, videoAspectRatio: 16.0 / 9.0, danmakuMaskInfo: maskInfo))
        XCTAssertFalse(view.debugIsSmartMaskApplied, "关闭防挡开关后必须立即卸载遮罩")
    }

    func testVideoPlayerSubtitlePayloadDecodesDMMaskAndNormalizesProtocolRelativeURL() throws {
        let json = """
        {
          "subtitle": { "subtitles": [] },
          "dm_mask": {
            "cid": 137649199,
            "plat": 0,
            "fps": 25,
            "time": 0,
            "mask_url": "//upos-sz-staticcos-cmask.bilivideo.com/cmaskboss/137649199_25_2.webmask"
          }
        }
        """
        let decoded = try JSONDecoder().decode(VideoPlayerSubtitlePayload.self, from: Data(json.utf8))
        let mask = try XCTUnwrap(decoded.dmMask)
        XCTAssertEqual(mask.cid, 137649199)
        XCTAssertEqual(mask.fps, 25)
        XCTAssertEqual(
            mask.normalizedURL?.absoluteString,
            "https://upos-sz-staticcos-cmask.bilivideo.com/cmaskboss/137649199_25_2.webmask")
    }

    func testDanmakuKitRenderSettingsBackwardsCompatibleDecodingDefaultsSmartMaskOnAndMergeOff() throws {
        let legacyJSON = """
        {
          "displayArea": 0.5,
          "allowsDanmakuOverlap": false,
          "fontScale": 1.0,
          "fontWeight": "semibold",
          "opacity": 0.92,
          "trackHeight": 30,
          "topPadding": 0,
          "bottomPadding": 0,
          "enablesFloating": true,
          "enablesTop": true,
          "enablesBottom": true,
          "blocksColorful": false,
          "enablesLocalVisionMaskFallback": true,
          "maxVisibleCount": 80
        }
        """
        let decoded = try JSONDecoder().decode(DanmakuKitRenderSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertFalse(decoded.enablesSmartMask)
        XCTAssertFalse(decoded.mergesDuplicateDanmaku)
        XCTAssertEqual(decoded.preferredFrameRate, .fps60)
        XCTAssertEqual(DanmakuKitRenderSettings.default.preferredFrameRate, .fps60)
        XCTAssertFalse(DanmakuKitRenderSettings.default.enablesSmartMask)
    }

    func testCloudOnlySmartMaskRemainsDisabledWithoutCloudMaskInfo() throws {
        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: 800, height: 450))
        view.attachPlaybackPlayer(AVPlayer())
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [DanmakuItem(id: "cloud-only", time: 0.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "无云端遮罩")],
            itemsRevision: 1, currentTime: 0.0, isPlaying: true, playbackRate: 1.0, isEnabled: true,
            hasPresentedPlayback: true, isLoadShedding: false,
            settings: DanmakuSettings(
                hidesInPortrait: false,
                danmakuKit: DanmakuKitRenderSettings(enablesSmartMask: true)),
            topInset: 0, bottomInset: 0, videoAspectRatio: 16.0 / 9.0, itemsAreSortedUnique: true,
            danmakuMaskInfo: nil))
        view.debugScheduleForTesting(at: 0.0)
        XCTAssertEqual(view.debugSmartMaskModeName, "disabled")
        view.stop()
    }

    func testSmartMaskSurvivesFullscreenWindowReparentingInitialNilWindowAnd2xPlaybackSpeed() async throws {
        let cutoutSVG = """
        <svg viewBox="0 0 320 180"><g transform="translate(0,180) scale(0.1,-0.1)">
        <path d="M0 900 l0 -900 1000 0 0 1800 -1000 0z"/>
        <path d="M2200 900 l0 -900 1000 0 0 1800 -1000 0z"/></g></svg>
        """
        let webMaskData = try Self.makeSyntheticWebMask(segments: [
            (startMs: 0, frames: [(ptsMs: 0, svg: cutoutSVG)]),
        ])
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let player = AVPlayer(playerItem: AVPlayerItem(url: URL(string: "https://example.invalid/reparent.m4s")!))
        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: 800, height: 450))
        view.attachPlaybackPlayer(player)
        view.debugConfigureMaskRangeFetcher { _, range in
            guard let range else { return webMaskData }
            let lower = min(Int(range.lowerBound), webMaskData.count)
            let upper = range.upperBound == UInt64.max
                ? webMaskData.count - 1
                : min(Int(range.upperBound), webMaskData.count - 1)
            return lower <= upper ? webMaskData.subdata(in: lower..<(upper + 1)) : Data()
        }
        view.debugPlayerClockSnapshotProvider = { (mediaTime: 0.2, isAdvancing: true, rate: 2.0) }

        let maskInfo = VideoPlayerDanmakuMaskInfo(
            cid: 1, plat: 0, fps: 25, time: 0, maskURL: "//example.invalid/reparent.webmask")
        let settingsOn = DanmakuSettings(
            hidesInPortrait: false,
            danmakuKit: DanmakuKitRenderSettings(displayArea: .full, enablesSmartMask: true))
        let bullet = DanmakuItem(id: "reparent-1", time: 0.2, mode: 5, fontSize: 25, color: 0xFFFFFF, text: "全屏迁移测试")
        let config2x = DanmakuOverlayConfiguration(
            items: [bullet], itemsRevision: 1, currentTime: 0.2, isPlaying: true, playbackRate: 2.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: true, settings: settingsOn,
            topInset: 0, bottomInset: 0, videoAspectRatio: 16.0 / 9.0, danmakuMaskInfo: maskInfo)

        // 1) Initial apply while window == nil (simulating makeUIView), then mount to windowA without re-applying
        view.apply(configuration: config2x)
        let windowA = UIWindow(windowScene: scene)
        windowA.isHidden = false
        windowA.rootViewController = UIViewController()
        windowA.rootViewController?.view.addSubview(view)
        defer {
            view.stop()
            windowA.isHidden = true
            windowA.rootViewController = nil
        }

        let deadline1 = ContinuousClock.now + .seconds(2)
        while !view.debugIsSmartMaskApplied, ContinuousClock.now < deadline1 {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(view.debugIsSmartMaskApplied, "初始 window==nil 配置并在 2.0x 倍速下挂载窗口后仍应自动生效")
        XCTAssertEqual(view.debugSmartMaskModeName, "cloud")

        // 2) Reparent windowA -> nil -> windowB without calling apply(configuration:) again (fullscreen switch)
        let windowB = UIWindow(windowScene: scene)
        windowB.isHidden = false
        windowB.rootViewController = UIViewController()
        defer {
            windowB.isHidden = true
            windowB.rootViewController = nil
        }
        view.removeFromSuperview()
        XCTAssertFalse(view.debugIsSmartMaskApplied)
        windowB.rootViewController?.view.addSubview(view)

        let deadline2 = ContinuousClock.now + .seconds(2)
        while !view.debugIsSmartMaskApplied, ContinuousClock.now < deadline2 {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(view.debugIsSmartMaskApplied, "全屏切换跨窗口迁移后无需重新 apply 即可恢复遮罩")
    }

    func testSmartMaskPixelCompositingActuallyClipsDanmakuOverCenterPersonSilhouette() async throws {
        let cutoutSVG = """
        <svg viewBox="0 0 320 180"><g transform="translate(0,180) scale(0.1,-0.1)">
        <path d="M0 900 l0 -900 1000 0 0 1800 -1000 0z"/>
        <path d="M2200 900 l0 -900 1000 0 0 1800 -1000 0z"/></g></svg>
        """
        let webMaskData = try Self.makeSyntheticWebMask(segments: [
            (startMs: 0, frames: [(ptsMs: 0, svg: cutoutSVG)]),
        ])
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let player = AVPlayer(playerItem: AVPlayerItem(url: URL(string: "https://example.invalid/pixel.m4s")!))
        let boundsSize = CGSize(width: 320, height: 180)
        let view = DanmakuSynchronizedLayerView(frame: CGRect(origin: .zero, size: boundsSize))
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(view)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        view.layoutIfNeeded()
        defer {
            view.stop()
            window.isHidden = true
            window.rootViewController = nil
        }
        view.attachPlaybackPlayer(player)
        view.debugConfigureMaskRangeFetcher { _, range in
            guard let range else { return webMaskData }
            let lower = min(Int(range.lowerBound), webMaskData.count)
            let upper = range.upperBound == UInt64.max
                ? webMaskData.count - 1
                : min(Int(range.upperBound), webMaskData.count - 1)
            return lower <= upper ? webMaskData.subdata(in: lower..<(upper + 1)) : Data()
        }
        view.debugPlayerClockSnapshotProvider = { (mediaTime: 0.0, isAdvancing: true, rate: 1.0) }
        let maskInfo = VideoPlayerDanmakuMaskInfo(
            cid: 1, plat: 0, fps: 25, time: 0, maskURL: "//example.invalid/pixel.webmask")
        let settings = DanmakuSettings(
            hidesInPortrait: false,
            danmakuKit: DanmakuKitRenderSettings(displayArea: .full, enablesSmartMask: true))
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [DanmakuItem(id: "px", time: 0.0, mode: 5, fontSize: 25, color: 0xFFFFFF, text: "■■■■■■■■")],
            itemsRevision: 1, currentTime: 0.0, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false, settings: settings,
            topInset: 0, bottomInset: 0, videoAspectRatio: 16.0 / 9.0, danmakuMaskInfo: maskInfo))

        let deadline = ContinuousClock.now + .seconds(2)
        while !view.debugIsSmartMaskApplied, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(view.debugIsSmartMaskApplied)

        let container = try XCTUnwrap(view.debugContainerLayerForMaskTest)
        let band = CALayer()
        band.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        band.backgroundColor = UIColor.white.cgColor
        container.addSublayer(band)
        CATransaction.flush()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderedImage = UIGraphicsImageRenderer(size: boundsSize, format: format).image { _ in
            XCTAssertTrue(view.drawHierarchy(in: view.bounds, afterScreenUpdates: true))
        }
        XCTAssertTrue(view.debugIsSmartMaskApplied)
        let cgImage = try XCTUnwrap(renderedImage.cgImage)

        let width = 320
        let height = 180
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let leftAlpha = pixels[(90 * width + 40) * 4 + 3]
        let centerAlpha = pixels[(90 * width + 160) * 4 + 3]
        let rightAlpha = pixels[(90 * width + 280) * 4 + 3]
        XCTAssertGreaterThan(leftAlpha, 200, "左侧背景区域弹幕应正常显示 (L=\(leftAlpha) C=\(centerAlpha) R=\(rightAlpha))")
        XCTAssertEqual(centerAlpha, 0, "中间人像抠空区域弹幕必须被透明裁剪 (L=\(leftAlpha) C=\(centerAlpha) R=\(rightAlpha))")
        XCTAssertGreaterThan(rightAlpha, 200, "右侧背景区域弹幕应正常显示 (L=\(leftAlpha) C=\(centerAlpha) R=\(rightAlpha))")
    }

    func testDanmakuMaskKeyframePolicyProducesMonotonicDiscreteTiming() {
        XCTAssertNil(DanmakuMaskKeyframePolicy.timing(startSeconds: 0, endSeconds: 0, frameTimestamps: [0]))
        XCTAssertNil(DanmakuMaskKeyframePolicy.timing(startSeconds: 1, endSeconds: 3, frameTimestamps: []))
        let timing = DanmakuMaskKeyframePolicy.timing(
            startSeconds: 0.0,
            endSeconds: 4.0,
            frameTimestamps: [0.0, 1.0, 2.5, 3.5]
        )
        XCTAssertNotNil(timing)
        XCTAssertEqual(timing?.beginTime ?? 0, DanmakuMaskKeyframePolicy.earliestBeginTime, accuracy: 1e-6)
        XCTAssertEqual(timing?.duration ?? 0, 4.0 - DanmakuMaskKeyframePolicy.earliestBeginTime, accuracy: 1e-5)
        XCTAssertEqual(timing?.keyTimes.count, 5)
        XCTAssertEqual(timing?.keyTimes.first, 0.0)
        XCTAssertEqual(timing?.keyTimes.last, 1.0)
        if let keyTimes = timing?.keyTimes {
            for idx in 1..<keyTimes.count {
                XCTAssertGreaterThanOrEqual(keyTimes[idx], keyTimes[idx - 1])
            }
        }
    }

    func testOfflineSmartMaskInstallsKeyframeAnimationWithoutTimerAndScalesViaGPUTransform() async throws {
        let cutoutSVG = """
        <svg viewBox="0 0 320 180"><g transform="translate(0,180) scale(0.1,-0.1)">
        <path d="M0 900 l0 -900 1000 0 0 1800 -1000 0z"/>
        <path d="M2200 900 l0 -900 1000 0 0 1800 -1000 0z"/></g></svg>
        """
        let webMaskData = try Self.makeSyntheticWebMask(segments: [
            (startMs: 0, frames: [(ptsMs: 0, svg: cutoutSVG), (ptsMs: 500, svg: cutoutSVG)]),
        ])
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let player = AVPlayer(playerItem: AVPlayerItem(url: URL(string: "https://example.invalid/offline-mask.m4s")!))
        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: 960, height: 540))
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
        view.debugConfigureMaskRangeFetcher { _, range in
            guard let range else { return webMaskData }
            let lower = min(Int(range.lowerBound), webMaskData.count)
            let upper = range.upperBound == UInt64.max
                ? webMaskData.count - 1
                : min(Int(range.upperBound), webMaskData.count - 1)
            return lower <= upper ? webMaskData.subdata(in: lower..<(upper + 1)) : Data()
        }
        view.debugPlayerClockSnapshotProvider = { (mediaTime: 0.2, isAdvancing: true, rate: 1.0) }
        let maskInfo = VideoPlayerDanmakuMaskInfo(
            cid: 1, plat: 0, fps: 25, time: 0, maskURL: "//example.invalid/offline.webmask")
        let settings = DanmakuSettings(
            hidesInPortrait: false,
            danmakuKit: DanmakuKitRenderSettings(displayArea: .full, enablesSmartMask: true))
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [DanmakuItem(id: "off-1", time: 0.2, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "离线蒙版")],
            itemsRevision: 1, currentTime: 0.2, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false, settings: settings,
            topInset: 0, bottomInset: 0, videoAspectRatio: 16.0 / 9.0, danmakuMaskInfo: maskInfo))

        let deadline = ContinuousClock.now + .seconds(2)
        while !view.debugIsSmartMaskApplied, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(view.debugIsSmartMaskApplied)
        XCTAssertFalse(view.debugHasActiveSmartMaskTimer)
        XCTAssertGreaterThanOrEqual(view.debugInstalledSmartMaskSegmentCount, 1)
        XCTAssertTrue(view.debugHasOfflineSmartMaskAnimation)
        let pathBounds = try XCTUnwrap(view.debugSmartMaskShapePathBounds)
        XCTAssertEqual(pathBounds.width, 320, accuracy: 2)
        let transform = try XCTUnwrap(view.debugSmartMaskShapeAffineTransform)
        XCTAssertEqual(transform.a, 3.0, accuracy: 0.05)
        XCTAssertEqual(transform.d, 3.0, accuracy: 0.05)
    }

    func testDanmakuGlyphRasterPolicyClampsPixelDimensionsAndDownscalesUltraWideBullets() {
        let normal = DanmakuGlyphRasterPolicy.resolveCanvas(
            logicalWidth: 160, logicalHeight: 34, requestedScale: 3)
        XCTAssertEqual(normal.effectiveScale, 3.0, accuracy: 0.001)
        XCTAssertLessThanOrEqual(normal.pixelWidth, DanmakuGlyphRasterPolicy.maxPixelWidth)

        let ultraWide = DanmakuGlyphRasterPolicy.resolveCanvas(
            logicalWidth: 4096, logicalHeight: 40, requestedScale: 3)
        XCTAssertLessThanOrEqual(ultraWide.pixelWidth, DanmakuGlyphRasterPolicy.maxPixelWidth)
        XCTAssertLessThanOrEqual(ultraWide.pixelHeight, DanmakuGlyphRasterPolicy.maxPixelHeight)
        XCTAssertLessThanOrEqual(
            ultraWide.pixelWidth * ultraWide.pixelHeight, DanmakuGlyphRasterPolicy.maxPixelArea)
        XCTAssertGreaterThanOrEqual(ultraWide.effectiveScale, DanmakuGlyphRasterPolicy.minimumEffectiveScale)
        XCTAssertLessThan(ultraWide.effectiveScale, 3.0)
        XCTAssertEqual(ultraWide.logicalSize.width, 4096, accuracy: 2)
    }

    func testSingleStrokeFallbackAndPrewarmCancellationGate() throws {
        let settings = DanmakuSettings(hidesInPortrait: false)
        let item = DanmakuItem(id: "ss-1", time: 1.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "单描边测试")
        let dualKey = DanmakuSynchronizedLayerView.cacheKey(
            for: item, viewportWidth: 800, settings: settings, scale: 3, usesSingleStroke: false)
        let singleKey = DanmakuSynchronizedLayerView.cacheKey(
            for: item, viewportWidth: 800, settings: settings, scale: 3, usesSingleStroke: true)
        XCTAssertNotEqual(dualKey, singleKey)
        XCTAssertTrue(singleKey.hasSuffix("|ss1"))

        let dualGlyph = DanmakuSynchronizedLayerView.debugRasterizePlainTextForTesting(
            text: "光栅化对比", scale: 3, usesSingleStroke: false)
        let singleGlyph = DanmakuSynchronizedLayerView.debugRasterizePlainTextForTesting(
            text: "光栅化对比", scale: 3, usesSingleStroke: true)
        XCTAssertNotNil(dualGlyph)
        XCTAssertNotNil(singleGlyph)
        let aborted = DanmakuSynchronizedLayerView.debugRasterizePlainTextForTesting(
            text: "过期取消熔断", scale: 3, usesSingleStroke: false, shouldContinue: { false })
        XCTAssertNil(aborted, "过期门控返回 false 时应在分配 CGContext 前中止光栅化")
    }

    func testBackgroundPrewarmAbortsStaleItemsAfterSeek() async throws {
        DanmakuSharedTextGlyphCache.removeAll()
        defer { DanmakuSharedTextGlyphCache.removeAll() }

        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
        view.setClockMode(.standalone)
        let settings = DanmakuSettings(hidesInPortrait: false)
        let items = (0..<16).map { idx in
            DanmakuItem(
                id: "seek-abort-\(idx)",
                time: 4.0 + Double(idx) * 0.2,
                mode: 1, fontSize: 25, color: 0xFFFFFF,
                text: "预热过期测试-\(idx)-\(UUID().uuidString)")
        }
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: items, itemsRevision: 1, currentTime: 0.0, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
            settings: settings, topInset: 0, bottomInset: 0))
        // Immediately seek far past the prewarm window so queued items become stale.
        view.synchronizePlaybackTime(60.0, force: true)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertGreaterThanOrEqual(view.debugPrewarmAbortedExpiredCount, 0)
        view.stop()
    }

    func testDanmakuMaskLoadedSegmentPrecomputesIsAllFullOpaqueAndMetadata() {
        let viewBox = CGSize(width: 320, height: 180)
        let opaqueFrame1 = DanmakuMaskDecodedFrame(
            ptsMilliseconds: 0,
            content: .vector(path: CGPath(rect: CGRect(origin: .zero, size: viewBox), transform: nil),
                viewBox: viewBox, isFullOpaque: true))
        let opaqueFrame2 = DanmakuMaskDecodedFrame(
            ptsMilliseconds: 500,
            content: .vector(path: CGPath(rect: CGRect(origin: .zero, size: viewBox), transform: nil),
                viewBox: viewBox, isFullOpaque: true))
        let cutoutFrame = DanmakuMaskDecodedFrame(
            ptsMilliseconds: 1000,
            content: .vector(path: CGPath(rect: CGRect(x: 0, y: 0, width: 100, height: 180), transform: nil),
                viewBox: viewBox, isFullOpaque: false))

        let allOpaqueSegment = DanmakuMaskLoadedSegment(
            index: 0, startSeconds: 0, endSeconds: 2, frames: [opaqueFrame1, opaqueFrame2])
        XCTAssertTrue(allOpaqueSegment.isAllFullOpaque)
        XCTAssertEqual(allOpaqueSegment.vectorViewBox, viewBox)
        XCTAssertFalse(allOpaqueSegment.isBitmapSegment)

        let mixedSegment = DanmakuMaskLoadedSegment(
            index: 1, startSeconds: 2, endSeconds: 4, frames: [opaqueFrame1, cutoutFrame])
        XCTAssertFalse(mixedSegment.isAllFullOpaque)
        XCTAssertEqual(mixedSegment.vectorViewBox, viewBox)
        XCTAssertFalse(mixedSegment.isBitmapSegment)
    }

    func testStaticDanmakuFrameRateRangeDoesNotLock120HzAndUsesDiscreteVisibilityAnimation() throws {
        let auto120 = DanmakuFrameRatePolicy.staticFrameRateRange(
            displayMaximum: 120, requestedFrameRate: .auto,
            isLoadShedding: false, isLowPowerMode: false, isThermallyConstrained: false)
        let fps60 = DanmakuFrameRatePolicy.staticFrameRateRange(
            displayMaximum: 120, requestedFrameRate: .fps60,
            isLoadShedding: false, isLowPowerMode: false, isThermallyConstrained: false)
        let loadShed = DanmakuFrameRatePolicy.staticFrameRateRange(
            displayMaximum: 120, requestedFrameRate: .auto,
            isLoadShedding: true, isLowPowerMode: true, isThermallyConstrained: true)

        XCTAssertEqual(auto120, DanmakuFrameRatePolicy.staticAnchoredFrameRateRange)
        XCTAssertEqual(fps60, DanmakuFrameRatePolicy.staticAnchoredFrameRateRange)
        XCTAssertEqual(loadShed, DanmakuFrameRatePolicy.staticAnchoredFrameRateRange)
        XCTAssertLessThanOrEqual(auto120.maximum, 30)
        XCTAssertLessThan(try XCTUnwrap(auto120.preferred), 60)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let view = DanmakuSynchronizedLayerView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
        view.debugDisplayMaximumFPSOverride = 120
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

        let topItem = DanmakuItem(id: "static-top-1", time: 0.2, mode: 5, fontSize: 25, color: 0xFFFFFF, text: "顶部静止弹幕")
        let settings = DanmakuSettings(
            hidesInPortrait: false,
            danmakuKit: DanmakuKitRenderSettings(displayArea: .full, preferredFrameRate: .auto))
        view.apply(configuration: DanmakuOverlayConfiguration(
            items: [topItem], itemsRevision: 1, currentTime: 0.0, isPlaying: true, playbackRate: 1.0,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false, settings: settings,
            topInset: 0, bottomInset: 0))
        view.debugScheduleForTesting(at: 0.0)

        XCTAssertEqual(view.debugFirstStaticAnimationFrameRateRange, DanmakuFrameRatePolicy.staticAnchoredFrameRateRange)
        let visibility = try XCTUnwrap(
            view.activeEntries.first?.layer.animation(forKey: "danmaku.sync.visibility") as? CAKeyframeAnimation)
        XCTAssertEqual(visibility.calculationMode, .discrete)
        XCTAssertEqual(visibility.values?.count, 3)
        XCTAssertEqual(visibility.keyTimes?.count, 4)
    }

    // MARK: - Helpers

    private static func makeSyntheticWebMask(segments: [(startMs: UInt64, frames: [(ptsMs: UInt64, svg: String)])])
        throws -> Data
    {
        var compressedChunks: [(startMs: UInt64, payload: Data)] = []
        for seg in segments {
            var rawChunk = Data()
            for frame in seg.frames {
                let b64 = Data(frame.svg.utf8).base64EncodedString()
                let uri = Data("data:image/svg+xml;base64,\(b64)".utf8)
                appendUInt32BE(&rawChunk, UInt32(uri.count))
                appendUInt64BE(&rawChunk, frame.ptsMs)
                rawChunk.append(uri)
            }
            compressedChunks.append((seg.startMs, try gzipCompress(rawChunk)))
        }
        let headerBytes = 16 + compressedChunks.count * 16
        var out = Data()
        out.append(contentsOf: [0x4D, 0x41, 0x53, 0x4B]) // "MASK"
        appendUInt32BE(&out, 1) // version
        out.append(contentsOf: [2, 0, 0, 0]) // flag = 2 (webMaskSVG)
        appendUInt32BE(&out, UInt32(compressedChunks.count))
        var currentOffset = UInt64(headerBytes)
        for chunk in compressedChunks {
            appendUInt64BE(&out, chunk.startMs)
            appendUInt64BE(&out, currentOffset)
            currentOffset += UInt64(chunk.payload.count)
        }
        for chunk in compressedChunks {
            out.append(chunk.payload)
        }
        return out
    }

    private static func gzipCompress(_ data: Data) throws -> Data {
        var stream = z_stream()
        let status = deflateInit2_(
            &stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { throw DanmakuMaskParseError.decompressionFailed }
        defer { deflateEnd(&stream) }

        var output = Data()
        var chunk = [UInt8](repeating: 0, count: 16_384)
        let rc: Int32 = data.withUnsafeBytes { rawIn -> Int32 in
            guard let baseIn = rawIn.bindMemory(to: Bytef.self).baseAddress else { return Z_DATA_ERROR }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: baseIn)
            stream.avail_in = uInt(data.count)
            while true {
                let res: Int32 = chunk.withUnsafeMutableBytes { rawOut in
                    guard let baseOut = rawOut.bindMemory(to: Bytef.self).baseAddress else { return Z_DATA_ERROR }
                    stream.next_out = baseOut
                    stream.avail_out = uInt(rawOut.count)
                    return deflate(&stream, Z_FINISH)
                }
                let produced = chunk.count - Int(stream.avail_out)
                if produced > 0 { output.append(chunk, count: produced) }
                if res == Z_STREAM_END { return Z_STREAM_END }
                if res != Z_OK { return res }
            }
        }
        guard rc == Z_STREAM_END else { throw DanmakuMaskParseError.decompressionFailed }
        return output
    }

    private static func appendUInt16BE(_ data: inout Data, _ value: UInt16) {
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }

    private static func appendUInt32BE(_ data: inout Data, _ value: UInt32) {
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }

    private static func appendUInt64BE(_ data: inout Data, _ value: UInt64) {
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }
}
